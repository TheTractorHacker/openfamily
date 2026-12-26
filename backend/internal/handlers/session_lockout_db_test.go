package handlers

import (
	"bufio"
	"bytes"
	"context"
	"encoding/json"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/coder/websocket"
	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"

	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/TheTractorHacker/openfamily/backend/internal/models"
	"github.com/TheTractorHacker/openfamily/backend/internal/push"
)

const lockPassword = "a-long-test-password"

// lockFixture runs the real sign-in, session and ingest routes with their
// middleware, for user c.
type lockFixture struct {
	*alertFixture
	t     *testing.T
	h     http.Handler
	email string
}

// lockPhone is one app install, or a browser when install is "".
type lockPhone struct {
	install, access, refresh, device, key, family string
}

func newLockFixture(t *testing.T) *lockFixture {
	fx := newAlertFixture(t)
	fx.srv.AuthLimit = nil
	f := &lockFixture{alertFixture: fx, t: t}
	hash, err := auth.HashPassword(lockPassword)
	if err != nil {
		t.Fatal(err)
	}
	if err := fx.pool.QueryRow(context.Background(),
		`UPDATE users SET password_hash = $2 WHERE id = $1 RETURNING email`, fx.c, hash).Scan(&f.email); err != nil {
		t.Fatal(err)
	}
	r := chi.NewRouter()
	r.Post("/auth/login", fx.srv.Login)
	r.Post("/auth/refresh", fx.srv.Refresh)
	r.Group(func(r chi.Router) {
		r.Use(middleware.RequireAuth(fx.srv.TM), middleware.RequireTokenVersion(fx.pool), middleware.RecordAppVersion(fx.pool))
		r.Get("/auth/sessions", fx.srv.ListSessions)
		r.Delete("/auth/sessions/{id}", fx.srv.RevokeSession)
		r.Post("/auth/logout", fx.srv.Logout)
		r.Post("/auth/logout-all", fx.srv.LogoutAll)
		r.Post("/me/password", fx.srv.ChangePassword)
		r.Post("/devices", fx.srv.RegisterDevice)
		r.Post("/devices/{id}/ingest-key", fx.srv.RotateDeviceIngestKey)
		r.Delete("/devices/{id}", fx.srv.DeleteDevice)
		r.Delete("/admin/sessions/{id}", fx.srv.AdminRevokeSession)
		r.Post("/admin/sessions/bulk-revoke", fx.srv.AdminBulkRevokeSessions)
	})
	r.Group(func(r chi.Router) {
		r.Use(middleware.RequireAuthOrDeviceIngestKey(fx.srv.TM, fx.pool))
		r.Post("/devices/heartbeat", fx.srv.HeartbeatDevice)
		r.Get("/push/stream", fx.srv.PushStream)
	})
	f.h = r
	return f
}

func (f *lockFixture) call(method, path string, p *lockPhone, authed bool, body any) (int, map[string]any) {
	f.t.Helper()
	b, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, bytes.NewReader(b))
	if p.install != "" {
		req.Header.Set("X-Install-Id", p.install)
		req.Header.Set("User-Agent", "Dart/3.5 (dart:io)")
	}
	if authed {
		req.Header.Set("Authorization", "Bearer "+p.access)
		if p.device != "" {
			req.Header.Set("X-Device-Id", p.device)
		}
	}
	w := httptest.NewRecorder()
	f.h.ServeHTTP(w, req)
	var out map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &out)
	return w.Code, out
}

func (f *lockFixture) login(p *lockPhone, signIn string) (int, map[string]any) {
	f.t.Helper()
	body := map[string]any{"email": f.email, "password": lockPassword}
	if signIn != "" {
		body["sign_in"] = signIn
	}
	code, out := f.call("POST", "/auth/login", p, false, body)
	if code == 200 {
		p.access, p.refresh = out["access_token"].(string), out["refresh_token"].(string)
		c, err := f.srv.TM.Parse(p.access, auth.AccessToken)
		if err != nil {
			f.t.Fatal(err)
		}
		p.family = c.SessionID
	}
	return code, out
}

func (f *lockFixture) doRefresh(p *lockPhone) (int, map[string]any) {
	f.t.Helper()
	code, out := f.call("POST", "/auth/refresh", p, false, map[string]any{"refresh_token": p.refresh})
	if code == 200 {
		p.access, p.refresh = out["access_token"].(string), out["refresh_token"].(string)
	}
	return code, out
}

// phone signs an app install in and registers its device.
func (f *lockFixture) phone(install string) *lockPhone {
	f.t.Helper()
	p := &lockPhone{install: install}
	if code, out := f.login(p, ""); code != 200 {
		f.t.Fatalf("login %s: %d %v", install, code, out)
	}
	code, out := f.call("POST", "/devices", p, true, map[string]any{"platform": "android", "name": install, "install_id": install})
	if code != 201 {
		f.t.Fatalf("register %s: %d %v", install, code, out)
	}
	p.device, p.key = out["id"].(string), out["ingest_key"].(string)
	f.wantReport(p, 204)
	return p
}

func (f *lockFixture) wantReport(p *lockPhone, want int) {
	f.t.Helper()
	b, _ := json.Marshal(map[string]any{"device_id": p.device})
	req := httptest.NewRequest("POST", "/devices/heartbeat", bytes.NewReader(b))
	req.Header.Set(middleware.DeviceKeyHeader, p.device+"."+p.key)
	w := httptest.NewRecorder()
	f.h.ServeHTTP(w, req)
	if w.Code != want {
		f.t.Fatalf("report of %s: %d, want %d", p.install, w.Code, want)
	}
}

func (f *lockFixture) want(what string, got, want int) {
	f.t.Helper()
	if got != want {
		f.t.Fatalf("%s: %d, want %d", what, got, want)
	}
}

func (f *lockFixture) alive(p *lockPhone, want int) {
	f.t.Helper()
	code, _ := f.call("GET", "/auth/sessions", p, true, nil)
	f.want("access token of "+p.install, code, want)
}

func (f *lockFixture) exec(sql string, args ...any) {
	f.t.Helper()
	if _, err := f.pool.Exec(context.Background(), sql, args...); err != nil {
		f.t.Fatal(err)
	}
}

func (f *lockFixture) count(sql string, args ...any) (n int) {
	f.t.Helper()
	if err := f.pool.QueryRow(context.Background(), sql, args...).Scan(&n); err != nil {
		f.t.Fatal(err)
	}
	return n
}

func (f *lockFixture) lockedOut(p *lockPhone) {
	f.t.Helper()
	f.alive(p, 401)
	f.wantReport(p, 401)
	code, _ := f.call("POST", "/devices/"+p.device+"/ingest-key", p, true, map[string]any{})
	f.want("new key with the old access token", code, 401)
	code, out := f.doRefresh(p)
	f.want("refresh", code, 401)
	if out["code"] != "signed_out" {
		f.t.Fatalf("refresh answer: %v", out)
	}
}

func TestRevokedPhoneStaysOutUntilPasswordTyped(t *testing.T) {
	for _, how := range []string{"user", "admin", "bulk", "logout-all", "delete-device"} {
		t.Run(how, func(t *testing.T) {
			f := newLockFixture(t)
			lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
			switch how {
			case "user":
				code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
				f.want("revoke", code, 204)
			case "admin":
				code, _ := f.call("DELETE", "/admin/sessions/"+lost.family, mine, true, nil)
				f.want("revoke", code, 204)
			case "bulk":
				code, out := f.call("POST", "/admin/sessions/bulk-revoke", mine, true, map[string]any{"mode": "all_except_current", "user_id": f.c})
				f.want("revoke", code, 200)
				if out["revoked"].(float64) != 1 {
					t.Fatalf("bulk: %v", out)
				}
			case "logout-all":
				code, _ := f.call("POST", "/auth/logout-all", mine, true, nil)
				f.want("logout-all", code, 200)
			case "delete-device":
				code, _ := f.call("DELETE", "/devices/"+lost.device, mine, true, nil)
				f.want("delete", code, 204)
			}
			f.lockedOut(lost)
			if how == "logout-all" {
				f.alive(mine, 401)
				f.wantReport(mine, 401)
				// The phone that asked is not locked: its owner signs in at once, also on an older app.
				code, _ := f.login(mine, "")
				f.want("own sign-in after logout-all", code, 200)
			} else {
				f.alive(mine, 200)
				f.wantReport(mine, 204)
			}
			// The updated app: a saved password never works, however often it is tried.
			for i := 0; i < 3; i++ {
				code, out := f.login(lost, "silent")
				f.want("silent sign-in", code, 401)
				if out["code"] != "signed_out" {
					t.Fatalf("silent answer: %v", out)
				}
			}
			f.wantReport(lost, 401)
			// Typed: back in, and (unless the device was deleted) the old key reports again.
			code, _ := f.login(lost, "typed")
			f.want("typed sign-in", code, 200)
			f.alive(lost, 200)
			if how != "delete-device" {
				f.wantReport(lost, 204)
			}
			// The lock is served: later automatic sign-ins work as before.
			code, _ = f.login(lost, "silent")
			f.want("silent sign-in later", code, 200)
		})
	}
}

// Apps up to 0.26.50 do not say who entered the password. When the answer to their
// automatic sign-in is lost they try again at any later time, without a refresh
// before it, so a locked one stays out until it is updated.
func TestRevokedPhoneWithOlderApp(t *testing.T) {
	f := newLockFixture(t)
	lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
	code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
	f.want("revoke", code, 204)
	code, _ = f.doRefresh(lost)
	f.want("refresh", code, 401)
	for i := 0; i < 3; i++ {
		code, out := f.login(lost, "")
		f.want("sign-in", code, 401)
		if out["error"] != signedOutUpdateMessage {
			t.Fatalf("answer: %v", out)
		}
		f.exec(`UPDATE sign_in_locks SET created_at = created_at - interval '1 day' WHERE user_id = $1`, f.c)
	}
	f.wantReport(lost, 401)
	code, _ = f.login(lost, "typed") // updated
	f.want("typed sign-in", code, 200)
	f.alive(lost, 200)
	f.wantReport(lost, 204)
	// A stale token turning up later must not lock the phone again.
	stale := *lost
	f.exec(`INSERT INTO refresh_sessions (jti, family_id, user_id, expires_at, revoked_at, ended_by, client_key)
		VALUES ('sl-'||$1::text, 'sl-'||$1::text, $1::uuid, now() + interval '1 day', now(), 'user', 'lost-phone-1')`, f.c)
	stale.refresh, _ = f.srv.TM.IssueRefreshWithID(f.c, "", 0, "sl-"+f.c)
	code, out := f.doRefresh(&stale)
	f.want("stale refresh", code, 401)
	if out["code"] != nil || f.count(`SELECT count(*) FROM sign_in_locks WHERE user_id = $1`, f.c) != 0 {
		t.Fatalf("stale token locked a live phone: %v", out)
	}
}

// A phone that cannot be updated gets in with a new password: the saved one is dead then.
// It shows its dead refresh token first, perhaps for the first time since the sign-out.
func TestPasswordChangeLiftsTheLock(t *testing.T) {
	const next = "another-long-password"
	for _, how := range []string{"revoke", "admin", "logout-all"} {
		t.Run(how, func(t *testing.T) {
			f := newLockFixture(t)
			old, mine := f.phone("old-phone-1"), f.phone("my-phone-1")
			var code int
			switch how {
			case "revoke":
				code, _ = f.call("DELETE", "/auth/sessions/"+old.family, mine, true, nil)
				f.want("revoke", code, 204)
			case "admin":
				code, _ = f.call("DELETE", "/admin/sessions/"+old.family, mine, true, nil)
				f.want("revoke", code, 204)
			case "logout-all":
				code, _ = f.call("POST", "/auth/logout-all", mine, true, nil)
				f.want("logout-all", code, 200)
				code, _ = f.login(mine, "typed")
				f.want("own sign-in", code, 200)
			}
			code, _ = f.call("POST", "/me/password", mine, true, map[string]any{"current_password": lockPassword, "new_password": next})
			f.want("change", code, 200)
			f.wantReport(old, 401)
			f.alive(old, 401)
			code, _ = f.doRefresh(old)
			f.want("refresh", code, 401)
			f.want("locks", f.count(`SELECT count(*) FROM sign_in_locks WHERE user_id = $1`, f.c), 0)
			code, _ = f.login(old, "")
			f.want("saved password", code, 401)
			f.wantReport(old, 401)
			code, _ = f.call("POST", "/auth/login", old, false, map[string]any{"email": f.email, "password": next})
			f.want("new password", code, 200)
		})
	}
}

func TestSilentSignInUnknownInstallWhileLocked(t *testing.T) {
	f := newLockFixture(t)
	lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
	fresh := &lockPhone{install: "reinstalled-1"}
	code, _ := f.login(fresh, "silent")
	f.want("silent on an unknown install, nothing locked", code, 200)
	code, _ = f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
	f.want("revoke", code, 204)
	again := &lockPhone{install: "reinstalled-2"}
	code, _ = f.login(again, "silent")
	f.want("silent on an unknown install while a phone is locked", code, 401)
	code, _ = f.login(mine, "silent")
	f.want("silent on a known install", code, 200)
	browser := &lockPhone{}
	code, _ = f.login(browser, "")
	f.want("browser", code, 200)
}

func (f *lockFixture) unlink(phones ...*lockPhone) {
	f.t.Helper()
	for _, p := range phones {
		f.exec(`UPDATE devices SET install_id = '' WHERE id = $1`, p.device)
	}
}

func (f *lockFixture) wantUnsure(want int) {
	f.t.Helper()
	f.want("phone_not_identified entries",
		f.count(`SELECT count(*) FROM audit_log WHERE user_id = $1 AND action = 'auth.phone_not_identified'`, f.c), want)
}

// A phone registered before install ids existed is not linked to its session. It
// is stopped only when it must be the one that was signed out.
func TestRevokeOfUnlinkedPhone(t *testing.T) {
	revoke := func(f *lockFixture, p, by *lockPhone) {
		t.Helper()
		code, _ := f.call("DELETE", "/auth/sessions/"+p.family, by, true, nil)
		f.want("revoke", code, 204)
	}
	t.Run("the only candidate", func(t *testing.T) {
		f := newLockFixture(t)
		lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		f.unlink(lost)
		revoke(f, lost, mine)
		f.wantReport(lost, 401)
		f.wantReport(mine, 204)
		f.wantUnsure(0)
		// The revoked session cannot bring it back.
		if err := middleware.LinkDeviceInstall(context.Background(), f.pool, f.c, lost.device, lost.install, lost.family); err != nil {
			t.Fatal(err)
		}
		f.wantReport(lost, 401)
	})
	t.Run("two unlinked phones", func(t *testing.T) {
		f := newLockFixture(t)
		lost, other, mine := f.phone("lost-phone-1"), f.phone("other-phone-1"), f.phone("my-phone-1")
		f.unlink(lost, other)
		revoke(f, lost, mine)
		f.wantReport(other, 204)
		f.wantReport(mine, 204)
		f.wantUnsure(1)
		f.alive(lost, 401)
		code, _ := f.login(lost, "silent")
		f.want("silent sign-in", code, 401)
	})
	// The signed-out app has no device any more; the unlinked phone is another one.
	for name, session := range map[string]string{
		"open":            `UPDATE refresh_sessions SET created_at = created_at WHERE family_id = $1`,
		"without install": `UPDATE refresh_sessions SET client_key = NULL WHERE family_id = $1`,
		"swept":           `UPDATE refresh_sessions SET client_key = NULL, revoked_at = now() WHERE family_id = $1`,
	} {
		t.Run("other phone, sign-in "+name, func(t *testing.T) {
			f := newLockFixture(t)
			pocket, left, mine := f.phone("pocket-phone-1"), f.phone("leftover-1"), f.phone("my-phone-1")
			f.unlink(pocket)
			f.exec(session, pocket.family)
			f.exec(`DELETE FROM devices WHERE id = $1`, left.device)
			revoke(f, left, mine)
			f.wantReport(pocket, 204)
			f.wantUnsure(1)
		})
	}
	t.Run("browser with an install id", func(t *testing.T) {
		f := newLockFixture(t)
		pocket, web, mine := f.phone("pocket-phone-1"), f.phone("web-app-1"), f.phone("my-phone-1")
		f.unlink(pocket)
		f.exec(`DELETE FROM devices WHERE id = $1`, web.device)
		f.exec(`UPDATE refresh_sessions SET user_agent = 'Mozilla/5.0' WHERE family_id = $1`, web.family)
		revoke(f, web, mine)
		f.wantReport(pocket, 204)
		f.wantUnsure(0)
	})
}

func TestLogoutEndsOnlyThisDevice(t *testing.T) {
	f := newLockFixture(t)
	a, b := f.phone("phone-aaaa"), f.phone("phone-bbbb")
	// Phone a was registered long ago; its request names the device.
	f.exec(`UPDATE devices SET install_id = '' WHERE id = $1`, a.device)
	code, _ := f.call("POST", "/auth/logout", a, true, nil)
	f.want("logout", code, 200)
	f.alive(a, 401)
	f.wantReport(a, 401)
	if code, out := f.doRefresh(a); code != 401 || out["code"] != nil {
		t.Fatalf("refresh after logout: %d %v", code, out)
	}
	f.alive(b, 200)
	f.wantReport(b, 204)
	if code, _ := f.doRefresh(b); code != 200 {
		t.Fatalf("other device's refresh: %d", code)
	}
	if n := f.count(`SELECT count(*) FROM sign_in_locks WHERE user_id = $1`, f.c); n != 0 {
		t.Fatalf("%d locks after an ordinary logout", n)
	}
	code, _ = f.login(a, "")
	f.want("sign in again", code, 200)
}

func TestPasswordChangeStillEndsEverything(t *testing.T) {
	f := newLockFixture(t)
	a, b := f.phone("phone-aaaa"), f.phone("phone-bbbb")
	code, _ := f.call("POST", "/me/password", a, true, map[string]any{"current_password": lockPassword, "new_password": "another-long-password"})
	if code != 200 {
		t.Fatalf("change: %d", code)
	}
	f.alive(a, 401)
	f.alive(b, 401)
	f.wantReport(a, 401)
	f.wantReport(b, 401)
	if code, _ := f.doRefresh(b); code != 401 {
		t.Fatalf("refresh: %d", code)
	}
	if n := f.count(`SELECT count(*) FROM devices WHERE user_id = $1 AND ingest_key_hash IS NOT NULL`, f.c); n != 0 {
		t.Fatalf("%d keys survive a password change", n)
	}
}

func TestIdleSweepKeepsReportingPhone(t *testing.T) {
	f := newLockFixture(t)
	ctx := context.Background()
	reporting, silent, dead := f.phone("phone-reports"), f.phone("phone-silent"), f.phone("phone-dead-key")
	browser := &lockPhone{}
	code, _ := f.login(browser, "")
	f.want("browser", code, 200)
	f.exec(`UPDATE refresh_sessions SET created_at = now() - interval '20 days' WHERE user_id = $1`, f.c)
	f.exec(`UPDATE devices SET last_seen = now() - interval '20 days' WHERE id = $1`, silent.device)
	f.exec(`UPDATE devices SET ingest_key_hash = NULL WHERE id = $1`, dead.device)
	f.wantReport(reporting, 204)
	if _, err := f.srv.SweepIdleSessions(ctx); err != nil {
		t.Fatal(err)
	}
	open := func(p *lockPhone) bool {
		return f.count(`SELECT count(*) FROM refresh_sessions WHERE family_id = $1 AND revoked_at IS NULL`, p.family) > 0
	}
	if !open(reporting) || open(silent) || open(dead) || open(browser) {
		t.Fatalf("open after sweep: reporting=%v silent=%v dead=%v browser=%v", open(reporting), open(silent), open(dead), open(browser))
	}
	// The user's list shows the report as activity.
	req := httptest.NewRequest("GET", "/auth/sessions", nil)
	req.Header.Set("Authorization", "Bearer "+reporting.access)
	w := httptest.NewRecorder()
	f.h.ServeHTTP(w, req)
	var list []sessionOut
	if err := json.Unmarshal(w.Body.Bytes(), &list); err != nil || len(list) != 1 || time.Since(list[0].LastUsedAt) > time.Hour {
		t.Fatalf("sessions: %v %s", err, w.Body.String())
	}
	code, out := f.call("POST", "/admin/sessions/bulk-revoke", reporting, true,
		map[string]any{"mode": "inactive", "days": 14, "user_id": f.c, "include_current": true, "dry_run": true})
	if code != 200 || out["count"].(float64) != 0 {
		t.Fatalf("a reporting phone counts as inactive: %d %v", code, out)
	}
	// Its refresh works; the swept phone is refused, logged as revoked and not as reuse, and not locked.
	code, _ = f.doRefresh(reporting)
	f.want("refresh of the reporting phone", code, 200)
	code, out = f.doRefresh(silent)
	if code != 401 || out["code"] != nil {
		t.Fatalf("swept refresh: %d %v", code, out)
	}
	if n := f.count(`SELECT count(*) FROM audit_log WHERE user_id = $1 AND action = 'auth.refresh_revoked'`, f.c); n != 1 {
		t.Fatalf("refresh_revoked entries: %d", n)
	}
	if n := f.count(`SELECT count(*) FROM audit_log WHERE user_id = $1 AND action = 'auth.refresh_reuse'`, f.c); n != 0 {
		t.Fatalf("refresh_reuse entries: %d", n)
	}
	code, _ = f.login(silent, "silent")
	f.want("an idle phone may still sign in by itself", code, 200)
}

// The server had already closed the sign-in by itself (idle, replaced, over the
// cap) when a person ends it: its access token must still stop at once.
func TestEndingAnAlreadyRevokedSessionStopsItsToken(t *testing.T) {
	for _, how := range []string{"user", "admin", "own-logout", "own-revoke", "delete-device"} {
		t.Run(how, func(t *testing.T) {
			f := newLockFixture(t)
			old, mine := f.phone("old-phone-1"), f.phone("my-phone-1")
			f.exec(`UPDATE refresh_sessions SET revoked_at = now() WHERE family_id = $1`, old.family)
			f.alive(old, 200) // an automatic ending leaves the access token to expire
			by := "user"
			switch how {
			case "user":
				code, _ := f.call("DELETE", "/auth/sessions/"+old.family, mine, true, nil)
				f.want("revoke", code, 404)
			case "admin":
				by = "admin"
				code, _ := f.call("DELETE", "/admin/sessions/"+old.family, mine, true, nil)
				f.want("revoke", code, 404)
			case "own-logout":
				by = "logout"
				code, _ := f.call("POST", "/auth/logout", old, true, nil)
				f.want("logout", code, 200)
			case "own-revoke":
				by = "logout"
				code, _ := f.call("DELETE", "/auth/sessions/"+old.family, old, true, nil)
				f.want("revoke", code, 404)
			case "delete-device":
				code, _ := f.call("DELETE", "/devices/"+old.device, mine, true, nil)
				f.want("delete", code, 204)
			}
			f.alive(old, 401)
			f.wantReport(old, 401)
			f.alive(mine, 200)
			f.wantReport(mine, 204)
			if n := f.count(`SELECT count(*) FROM refresh_sessions WHERE family_id = $1 AND ended_by IS DISTINCT FROM $2`, old.family, by); n != 0 {
				t.Fatalf("%d tokens not marked as ended by %s", n, by)
			}
		})
	}
	t.Run("counts only open ones", func(t *testing.T) {
		f := newLockFixture(t)
		a, b := f.phone("phone-aaaa"), f.phone("phone-bbbb")
		f.exec(`UPDATE refresh_sessions SET revoked_at = now() WHERE family_id = $1`, a.family)
		n, err := f.srv.signOutSessions(context.Background(), []string{a.family, b.family}, endedByAdmin)
		if err != nil || n != 1 {
			t.Fatalf("ended %d, %v; want 1", n, err)
		}
		f.alive(a, 401)
		f.alive(b, 401)
	})
	t.Run("replaced sign-in of a live phone", func(t *testing.T) {
		f := newLockFixture(t)
		p, mine := f.phone("phone-aaaa"), f.phone("my-phone-1")
		before := *p
		code, _ := f.login(p, "")
		f.want("sign in again", code, 200)
		code, _ = f.call("DELETE", "/auth/sessions/"+before.family, mine, true, nil)
		f.want("revoke", code, 404)
		f.alive(&before, 401)
		f.alive(p, 200)
		f.wantReport(p, 204)
	})
}

func TestSignOutClosesBearerPushStream(t *testing.T) {
	f := newLockFixture(t)
	f.srv.Direct = push.NewDirectBroker(f.pool)
	ts := httptest.NewServer(f.h)
	t.Cleanup(ts.Close)
	open := func(p *lockPhone) *sseStream {
		d := &directFixture{alertFixture: f.alertFixture, ts: ts}
		s := d.open(t, func(r *http.Request) {
			r.Header.Del(middleware.DeviceKeyHeader)
			r.Header.Set("Authorization", "Bearer "+p.access)
			r.URL.RawQuery = "device_id=" + p.device
		})
		if s.resp.StatusCode != 200 {
			t.Fatalf("stream of %s: %d", p.install, s.resp.StatusCode)
		}
		s.waitFor(t, "event: hello")
		return s
	}
	// The periodic check takes 20 s here, so only closing by session is quick
	// enough. Without a reporting key no stream is closed through its device.
	lost, other, mine := f.phone("lost-phone-1"), f.phone("other-phone-1"), f.phone("my-phone-1")
	f.exec(`UPDATE devices SET ingest_key_hash = NULL WHERE user_id = $1`, f.c)
	a, b, c := open(lost), open(other), open(mine)
	code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
	f.want("revoke", code, 204)
	a.closed(t)
	code, _ = f.call("POST", "/auth/logout", other, true, nil)
	f.want("logout", code, 200)
	b.closed(t)
	if !f.srv.Direct.IsConnected(mine.device) {
		t.Fatal("the stream of another sign-in was closed")
	}
	c.cancel()

	// The check itself, as made on connecting and periodically.
	valid := func(p *lockPhone, sid string) bool {
		v := 0
		return f.srv.pushCredentialValid(context.Background(), f.c, p.device, sid, &v, nil, "")
	}
	if valid(lost, lost.family) || !valid(mine, mine.family) || !valid(mine, "") {
		t.Fatalf("valid: lost=%v mine=%v no session=%v", valid(lost, lost.family), valid(mine, mine.family), valid(mine, ""))
	}
	// Authenticated just before the sign-out, connecting just after it.
	req := httptest.NewRequest("GET", "/push/stream?device_id="+lost.device, nil)
	req = req.WithContext(middleware.ContextWithClaims(req.Context(), &auth.Claims{UserID: f.c, SessionID: lost.family}))
	w := httptest.NewRecorder()
	f.srv.PushStream(w, req)
	f.want("late stream", w.Code, 401)
}

// Requests that passed authentication just before a sign-out reach the handler
// after it: they must not bring the reporting key back.
func TestKeyIssueRacingASignOut(t *testing.T) {
	f := newLockFixture(t)
	r := chi.NewRouter() // the handlers alone: authentication already happened
	r.Post("/devices", f.srv.RegisterDevice)
	r.Post("/devices/{id}/ingest-key", f.srv.RotateDeviceIngestKey)
	register := func(sid, install string) int {
		code, _ := callAs(t, r, "POST", "/devices", f.c, sid, map[string]any{"platform": "android", "name": "x", "install_id": install})
		return code
	}
	rotate := func(sid, device string) int {
		code, _ := callAs(t, r, "POST", "/devices/"+device+"/ingest-key", f.c, sid, map[string]any{})
		return code
	}
	lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
	code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
	f.want("revoke", code, 204)
	f.want("register again", register(lost.family, lost.install), 401)
	f.want("register as new", register(lost.family, "brand-new-install"), 401)
	f.want("rotate", rotate(lost.family, lost.device), 401)
	if n := f.count(`SELECT count(*) FROM devices WHERE user_id = $1`, f.c); n != 2 {
		t.Fatalf("%d devices, want 2", n)
	}
	if n := f.count(`SELECT count(*) FROM devices WHERE id = $1 AND ingest_key_suspended_at IS NOT NULL`, lost.device); n != 1 {
		t.Fatal("the key is no longer suspended")
	}
	f.want("live sign-in registers", register(mine.family, mine.install), 200)
	f.want("live sign-in rotates", rotate(mine.family, mine.device), 200)
	f.want("no session id: rotates", rotate("", mine.device), 200)
	f.want("no session id: registers", register("", "sidless-install"), 201)

	// A revocation under way: the request waits for it and is then refused.
	for name, issue := range map[string]func(p *lockPhone) int{
		"register": func(p *lockPhone) int { return register(p.family, p.install) },
		"insert":   func(p *lockPhone) int { return register(p.family, "another-install") },
		"rotate":   func(p *lockPhone) int { return rotate(p.family, p.device) },
		"link": func(p *lockPhone) int {
			if err := middleware.LinkDeviceInstall(context.Background(), f.pool, f.c, p.device, p.install, p.family); err != nil {
				return 500
			}
			return 401 // it has no answer; the key is checked below
		},
	} {
		p := f.phone("racing-" + name)
		ctx := context.Background()
		tx, err := f.pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		defer tx.Rollback(ctx)
		if _, _, err := endFamilies(ctx, tx, []string{p.family}, endedByUser); err != nil {
			t.Fatal(err)
		}
		if _, err := tx.Exec(ctx, `UPDATE devices SET ingest_key_suspended_at = now() WHERE id = $1`, p.device); err != nil {
			t.Fatal(err)
		}
		done := make(chan int, 1)
		go func() { done <- issue(p) }()
		select {
		case code := <-done:
			t.Fatalf("%s did not wait for the revocation: %d", name, code)
		case <-time.After(300 * time.Millisecond):
		}
		if err := tx.Commit(ctx); err != nil {
			t.Fatal(err)
		}
		f.want(name+" during a revocation", <-done, 401)
		f.wantReport(p, 401)
	}
}

// Logout from a phone that neither names its device nor is linked to one.
func TestLogoutOfUnlinkedPhoneStopsItsKey(t *testing.T) {
	f := newLockFixture(t)
	a, other, linked := f.phone("phone-aaaa"), f.phone("other-phone-1"), f.phone("linked-phone-1")
	f.exec(`UPDATE devices SET install_id = '' WHERE id IN ($1, $2)`, a.device, other.device)
	// A browser is no phone: its logout stops nobody's reporting.
	browser := &lockPhone{}
	code, _ := f.login(browser, "")
	f.want("browser", code, 200)
	code, _ = f.call("POST", "/auth/logout", browser, true, nil)
	f.want("browser logout", code, 200)
	f.wantReport(a, 204)
	f.wantReport(other, 204)

	anon := *a
	anon.device = ""
	code, _ = f.call("POST", "/auth/logout", &anon, true, nil)
	f.want("logout", code, 200)
	f.wantReport(other, 204) // cannot be told apart from a, so neither is stopped
	f.wantReport(linked, 204)
	f.wantUnsure(1)
	if n := f.count(`SELECT count(*) FROM sign_in_locks WHERE user_id = $1`, f.c); n != 0 {
		t.Fatalf("%d locks after an ordinary logout", n)
	}

	// Once the other phone has been opened, a is the only one left.
	code, _ = f.login(a, "")
	f.want("sign in again", code, 200)
	f.exec(`UPDATE devices SET install_id = $2 WHERE id = $1`, other.device, other.install)
	anon = *a
	anon.device = ""
	code, _ = f.call("POST", "/auth/logout", &anon, true, nil)
	f.want("second logout", code, 200)
	f.wantReport(a, 401)
	f.wantReport(other, 204)
	f.wantReport(linked, 204)
	f.wantUnsure(1)
	code, _ = f.login(a, "")
	f.want("sign in again", code, 200)
	f.alive(a, 200)
	f.wantReport(a, 204)
}

// A phone shows a push without being signed in, so a signed-out one must not be
// a recipient anywhere, and must be one again after the password was typed.
func TestSignedOutPhoneGetsNoPush(t *testing.T) {
	const token, endpoint = "ios-token-1", "https://ntfy.example/lost"
	for _, platform := range []string{"ios", "android", "direct"} {
		for _, how := range []string{"revoke", "logout", "logout-all", "password"} {
			t.Run(platform+" "+how, func(t *testing.T) {
				f := newLockFixture(t)
				f.srv.Direct = push.NewDirectBroker(f.pool)
				ctx := context.Background()
				lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
				switch platform {
				case "ios":
					// Also an older registration of the same phone, without a key.
					f.exec(`UPDATE devices SET platform = 'ios', push_token = $2 WHERE id = $1`, lost.device, token)
					f.exec(`INSERT INTO devices (user_id, platform, push_token) VALUES ($1, 'ios', $2)`, f.c, token)
				case "android":
					f.exec(`UPDATE devices SET unifiedpush_endpoint = $2 WHERE id = $1`, lost.device, endpoint)
					f.exec(`INSERT INTO devices (user_id, platform, unifiedpush_endpoint) VALUES ($1, 'android', $2)`, f.c, endpoint)
				case "direct":
					f.exec(`UPDATE devices SET push_transport = 'direct' WHERE id = $1`, lost.device)
				}
				var circle, geofence, place, event string
				one := func(dst *string, sql string, args ...any) {
					t.Helper()
					if err := f.pool.QueryRow(ctx, sql, args...).Scan(dst); err != nil {
						t.Fatal(err)
					}
				}
				one(&circle, `SELECT a.circle_id::text FROM live_circle_members a JOIN live_circle_members c ON c.circle_id = a.circle_id
					WHERE a.user_id = $1 AND c.user_id = $2 LIMIT 1`, f.a, f.c)
				one(&place, `INSERT INTO places (family_id, name, geom, radius_meters)
					VALUES ($1, 'p', ST_SetSRID(ST_MakePoint(-75, 40), 4326), 200) RETURNING id::text`, f.f1)
				one(&geofence, `INSERT INTO geofences (family_id, place_id) VALUES ($1, $2) RETURNING id::text`, f.f1, place)
				one(&event, `INSERT INTO geofence_events (geofence_id, user_id, place_id, event_type, ts, created_at)
					VALUES ($1, $2, $3, 'enter', now(), now() - interval '1 hour') RETURNING id::text`, geofence, f.a, place)

				// Pushes to c's phones, by the path that sent them.
				toC := func() map[string]int {
					out := map[string]int{}
					take := func(path string) {
						f.push.mu.Lock()
						defer f.push.mu.Unlock()
						for _, n := range f.push.sent {
							if n.PushToken == token || n.UnifiedPushEndpoint == endpoint || n.DeviceID == lost.device {
								out[path]++
							}
						}
						f.push.sent = nil
					}
					take("before")
					delete(out, "before")
					f.srv.pushChatMessage(ctx, chatMessageOut{CircleID: circle, SenderID: f.a, Body: "hi"})
					take("chat")
					f.srv.pushFamilyAlert(ctx, f.f1, f.a, "", "t", "b")
					take("alert")
					f.srv.pushUsers(ctx, []string{f.c}, "t", "b")
					take("users")
					f.srv.dispatchSilentCommand(ctx, "t", []byte("{}"), f.c)
					take("command")
					f.exec(`DELETE FROM geofence_event_devices WHERE event_id = $1`, event)
					tx, err := f.pool.Begin(ctx)
					if err != nil {
						t.Fatal(err)
					}
					if err := f.srv.createEventDeviceRows(ctx, tx, event, f.a, f.f1, "enter"); err != nil {
						t.Fatal(err)
					}
					var n int
					if err := tx.QueryRow(ctx, `SELECT count(*) FROM geofence_event_devices g JOIN devices d ON d.id = g.device_id
						WHERE g.event_id = $1 AND d.user_id = $2`, event, f.c).Scan(&n); err != nil {
						t.Fatal(err)
					}
					_ = tx.Rollback(ctx)
					if n > 0 {
						out["place alert"] = n
					}
					// Already queued for the phone before it was signed out.
					f.exec(`INSERT INTO geofence_event_devices (event_id, device_id, push_sent, push_attempts) VALUES ($1, $2, FALSE, 1)`, event, lost.device)
					f.srv.redispatchFailedPushes(ctx)
					take("place alert retry")
					return out
				}
				if got := toC(); len(got) != 6 {
					t.Fatalf("before the sign-out only %v", got)
				}
				var code int
				switch how {
				case "revoke":
					code, _ = f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
				case "logout":
					code, _ = f.call("POST", "/auth/logout", lost, true, nil)
				case "logout-all":
					code, _ = f.call("POST", "/auth/logout-all", mine, true, nil)
				case "password":
					code, _ = f.call("POST", "/me/password", mine, true, map[string]any{"current_password": lockPassword, "new_password": "another-long-password"})
				}
				if code != 200 && code != 204 {
					t.Fatalf("%s: %d", how, code)
				}
				if got := toC(); len(got) != 0 {
					t.Fatalf("still sent to the signed-out phone: %v", got)
				}
				if how == "password" {
					hash, _ := auth.HashPassword(lockPassword)
					f.exec(`UPDATE users SET password_hash = $2 WHERE id = $1`, f.c, hash)
				}
				code, _ = f.login(lost, "typed")
				f.want("typed sign-in", code, 200)
				f.alive(lost, 200)
				if got := toC(); len(got) != 6 {
					t.Fatalf("after signing in again only %v", got)
				}
			})
		}
	}
}

func TestStaleWakeSkipsSignedOutPhone(t *testing.T) {
	f := newLockFixture(t)
	lost, other := f.phone("lost-phone-1"), f.phone("other-phone-1")
	now := time.Now()
	f.exec(`UPDATE devices SET unifiedpush_endpoint = 'https://ntfy.example/' || id, last_seen = $2 WHERE id = $1`, lost.device, now.Add(-40*time.Minute))
	f.exec(`UPDATE devices SET unifiedpush_endpoint = 'https://ntfy.example/' || id, last_seen = $2 WHERE id = $1`, other.device, now.Add(-50*time.Minute))
	asked := func() (out []string) {
		devs, _, err := f.srv.staleWakeCandidates(context.Background(), now)
		if err != nil {
			t.Fatal(err)
		}
		for _, d := range devs {
			if d.userID == f.c {
				out = append(out, d.id)
			}
		}
		return out
	}
	if got := asked(); len(got) != 1 || got[0] != lost.device {
		t.Fatalf("before: %v", got)
	}
	f.exec(`UPDATE devices SET ingest_key_suspended_at = now() WHERE id = $1`, lost.device)
	if got := asked(); len(got) != 1 || got[0] != other.device {
		t.Fatalf("after: %v, want the other phone", got)
	}
}

// "Revoke inactive sign-ins" tidies up: it never stops a phone's reporting.
func TestBulkRevokeInactiveDoesNotLockOut(t *testing.T) {
	f := newLockFixture(t)
	mine, idle, pocket := f.phone("my-phone-1"), f.phone("idle-phone-1"), f.phone("pocket-phone-1")
	f.exec(`UPDATE refresh_sessions SET created_at = now() - interval '20 days' WHERE family_id IN ($1, $2)`, idle.family, pocket.family)
	f.exec(`UPDATE devices SET last_seen = now() - interval '20 days' WHERE id = $1`, idle.device)
	f.unlink(pocket)
	f.exec(`UPDATE refresh_sessions SET client_key = NULL WHERE family_id = $1`, pocket.family)
	body := map[string]any{"mode": "inactive", "days": 14, "user_id": f.c}
	code, out := f.call("POST", "/admin/sessions/bulk-revoke", mine, true, body)
	if code != 200 || out["revoked"].(float64) != 1 {
		t.Fatalf("bulk: %d %v", code, out)
	}
	f.wantReport(idle, 204)
	f.wantReport(pocket, 204)
	if code, _ := f.doRefresh(pocket); code != 200 {
		t.Fatalf("the reporting phone was signed out: %d", code)
	}
	code, out = f.doRefresh(idle)
	if code != 401 || out["code"] != nil {
		t.Fatalf("refresh: %d %v", code, out)
	}
	code, _ = f.login(idle, "silent")
	f.want("silent sign-in", code, 200)
}

func TestIdleSweepKeepsUnlinkedReportingPhone(t *testing.T) {
	f := newLockFixture(t)
	pocket := f.phone("pocket-phone-1")
	browser := &lockPhone{}
	code, _ := f.login(browser, "")
	f.want("browser", code, 200)
	f.unlink(pocket)
	f.exec(`UPDATE refresh_sessions SET created_at = now() - interval '20 days' WHERE user_id = $1`, f.c)
	open := func(p *lockPhone) int {
		if _, err := f.srv.SweepIdleSessions(context.Background()); err != nil {
			t.Fatal(err)
		}
		return f.count(`SELECT count(*) FROM refresh_sessions WHERE family_id = $1 AND revoked_at IS NULL`, p.family)
	}
	if open(pocket) != 1 || open(browser) != 0 {
		t.Fatal("want the reporting phone kept and the browser swept")
	}
	f.exec(`UPDATE devices SET last_seen = now() - interval '20 days' WHERE id = $1`, pocket.device)
	f.want("open after the phone went quiet", open(pocket), 0)
}

// A lock on one phone must not refuse another one that merely was not used for
// long, however old its refresh token is.
func TestLockDoesNotRefuseAnotherIdlePhone(t *testing.T) {
	const swept = `UPDATE refresh_sessions SET client_key = NULL, revoked_at = now() WHERE family_id = $1`
	const expired = `UPDATE refresh_sessions SET client_key = NULL, expires_at = now() - interval '1 hour' WHERE family_id = $1`
	const purged = `DELETE FROM refresh_sessions WHERE family_id = $1`
	for _, tc := range []struct {
		name, sql string
		oldToken  bool
	}{{"swept", swept, false}, {"expired row", expired, false}, {"expired token", expired, true}, {"purged", purged, true}} {
		t.Run(tc.name, func(t *testing.T) {
			f := newLockFixture(t)
			a, b, mine := f.phone("lost-phone-1"), f.phone("idle-phone-1"), f.phone("my-phone-1")
			f.unlink(b)
			f.exec(tc.sql, b.family)
			code, _ := f.call("DELETE", "/auth/sessions/"+a.family, mine, true, nil)
			f.want("revoke", code, 204)
			expire := func(p *lockPhone) {
				c, err := f.srv.TM.Parse(p.refresh, auth.RefreshToken)
				if err != nil {
					t.Fatal(err)
				}
				old := auth.NewTokenManager("secret-secret-secret-secret-1234", time.Minute, -time.Minute)
				if p.refresh, err = old.IssueRefreshWithID(f.c, "", 0, c.ID); err != nil {
					t.Fatal(err)
				}
			}
			if tc.oldToken {
				expire(b)
			}
			code, out := f.doRefresh(b)
			if code != 401 || out["code"] != nil {
				t.Fatalf("refresh of b: %d %v", code, out)
			}
			code, _ = f.login(b, "silent")
			f.want("silent sign-in of b", code, 200)

			// The lost phone, installed again after its own token expired, stays out.
			expire(a)
			f.exec(`UPDATE refresh_sessions SET expires_at = now() - interval '40 days' WHERE family_id = $1`, a.family)
			if err := f.srv.refreshSessions().Purge(context.Background()); err != nil {
				t.Fatal(err)
			}
			a.install = "lost-reinstalled"
			code, out = f.doRefresh(a)
			if code != 401 || out["code"] != "signed_out" {
				t.Fatalf("refresh of a: %d %v", code, out)
			}
			code, _ = f.login(a, "silent")
			f.want("silent sign-in of a", code, 401)
		})
	}
	t.Run("forged token teaches nothing", func(t *testing.T) {
		f := newLockFixture(t)
		a, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		code, _ := f.call("DELETE", "/auth/sessions/"+a.family, mine, true, nil)
		f.want("revoke", code, 204)
		x := &lockPhone{install: "unknown-1"}
		x.refresh, _ = auth.NewTokenManager("another-secret-another-secret-12", time.Minute, -time.Minute).IssueRefreshWithID(f.c, "", 0, "forged")
		code, _ = f.doRefresh(x)
		f.want("refresh", code, 401)
		code, _ = f.login(x, "silent")
		f.want("silent sign-in", code, 401)
	})
}

// waitForSignInLock returns once some transaction waits for a lockSignIns lock.
func (f *lockFixture) waitForSignInLock(what string, done <-chan int) {
	f.t.Helper()
	for i := 0; i < 200; i++ {
		select {
		case code := <-done:
			f.t.Fatalf("%s did not wait: %d", what, code)
		case <-time.After(25 * time.Millisecond):
		}
		if f.count(`SELECT count(*) FROM pg_locks WHERE locktype = 'advisory' AND NOT granted`) > 0 {
			return
		}
	}
	f.t.Fatalf("%s never waited for the lock", what)
}

func (f *lockFixture) lockTx() pgx.Tx {
	f.t.Helper()
	tx, err := f.pool.Begin(context.Background())
	if err != nil {
		f.t.Fatal(err)
	}
	f.t.Cleanup(func() { _ = tx.Rollback(context.Background()) })
	if err := lockSignIns(context.Background(), tx, f.c); err != nil {
		f.t.Fatal(err)
	}
	return tx
}

// An automatic sign-in that arrives while the phone is being signed out waits,
// is refused, and leaves the lock in place.
func TestSilentSignInRacingASignOut(t *testing.T) {
	for _, mode := range []string{"silent", ""} {
		t.Run("mode "+mode, func(t *testing.T) {
			f := newLockFixture(t)
			lost, ctx := f.phone("lost-phone-1"), context.Background()
			tx := f.lockTx()
			if _, err := signOutFamilies(ctx, tx, []string{lost.family}, endedByUser); err != nil {
				t.Fatal(err)
			}
			again := *lost
			done := make(chan int, 1)
			go func() { code, _ := f.login(&again, mode); done <- code }()
			f.waitForSignInLock("sign-in", done)
			if err := tx.Commit(ctx); err != nil {
				t.Fatal(err)
			}
			f.want("sign-in during a sign-out", <-done, 401)
			f.want("locks", f.count(`SELECT count(*) FROM sign_in_locks WHERE user_id = $1 AND install_id = $2`, f.c, lost.install), 1)
			f.want("live sign-ins", f.count(`SELECT count(*) FROM refresh_sessions WHERE user_id = $1 AND revoked_at IS NULL`, f.c), 0)
			f.lockedOut(lost)
		})
	}
	t.Run("credentials changed", func(t *testing.T) {
		f := newLockFixture(t)
		p, ctx := &lockPhone{install: "phone-aaaa"}, context.Background()
		tx := f.lockTx()
		if _, err := tx.Exec(ctx, `UPDATE users SET token_version = token_version + 1 WHERE id = $1`, f.c); err != nil {
			t.Fatal(err)
		}
		done := make(chan int, 1)
		go func() { code, _ := f.login(p, "typed"); done <- code }()
		f.waitForSignInLock("sign-in", done)
		if err := tx.Commit(ctx); err != nil {
			t.Fatal(err)
		}
		f.want("sign-in during a password change", <-done, 503)
		f.want("sign-ins", f.count(`SELECT count(*) FROM refresh_sessions WHERE user_id = $1`, f.c), 0)
	})
}

// The other way round: every way of ending a sign-in waits for a sign-in that is
// being opened.
func TestEverySignOutWaitsForASignIn(t *testing.T) {
	for name, tc := range map[string]struct {
		want int
		do   func(f *lockFixture, lost, mine *lockPhone) int
	}{
		"revoke": {204, func(f *lockFixture, lost, mine *lockPhone) int {
			code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
			return code
		}},
		"admin": {204, func(f *lockFixture, lost, mine *lockPhone) int {
			code, _ := f.call("DELETE", "/admin/sessions/"+lost.family, mine, true, nil)
			return code
		}},
		"bulk": {200, func(f *lockFixture, lost, mine *lockPhone) int {
			code, _ := f.call("POST", "/admin/sessions/bulk-revoke", mine, true, map[string]any{"mode": "all_except_current", "user_id": f.c})
			return code
		}},
		"logout": {200, func(f *lockFixture, lost, mine *lockPhone) int {
			code, _ := f.call("POST", "/auth/logout", lost, true, nil)
			return code
		}},
		"logout-all": {200, func(f *lockFixture, lost, mine *lockPhone) int {
			code, _ := f.call("POST", "/auth/logout-all", mine, true, nil)
			return code
		}},
		"delete-device": {204, func(f *lockFixture, lost, mine *lockPhone) int {
			code, _ := f.call("DELETE", "/devices/"+lost.device, mine, true, nil)
			return code
		}},
		"password": {200, func(f *lockFixture, lost, mine *lockPhone) int {
			code, _ := f.call("POST", "/me/password", mine, true, map[string]any{"current_password": lockPassword, "new_password": lockPassword + "-2"})
			return code
		}},
	} {
		t.Run(name, func(t *testing.T) {
			f := newLockFixture(t)
			lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
			tx := f.lockTx()
			done := make(chan int, 1)
			go func() { done <- tc.do(f, lost, mine) }()
			f.waitForSignInLock(name, done)
			if err := tx.Commit(context.Background()); err != nil {
				t.Fatal(err)
			}
			f.want(name, <-done, tc.want)
			f.alive(lost, 401)
		})
	}
}

// Deleting a device that is not linked to any app install.
func TestDeleteUnlinkedDevice(t *testing.T) {
	del := func(f *lockFixture, device string, by *lockPhone) {
		t.Helper()
		code, _ := f.call("DELETE", "/devices/"+device, by, true, nil)
		f.want("delete", code, 204)
	}
	t.Run("the only candidate", func(t *testing.T) {
		f := newLockFixture(t)
		lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		f.unlink(lost)
		del(f, lost.device, mine)
		f.alive(lost, 401)
		code, out := f.doRefresh(lost)
		if code != 401 || out["code"] != "signed_out" {
			t.Fatalf("refresh: %d %v", code, out)
		}
		code, _ = f.login(lost, "silent")
		f.want("silent sign-in", code, 401)
		f.alive(mine, 200)
		f.wantReport(mine, 204)
		f.wantUnsure(0)
	})
	t.Run("sign-in without install id", func(t *testing.T) {
		f := newLockFixture(t)
		lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		f.unlink(lost)
		f.exec(`UPDATE refresh_sessions SET client_key = NULL WHERE family_id = $1`, lost.family)
		del(f, lost.device, mine)
		f.alive(lost, 401)
		f.alive(mine, 200)
		f.wantUnsure(0)
	})
	t.Run("two phones", func(t *testing.T) {
		f := newLockFixture(t)
		lost, other, mine := f.phone("lost-phone-1"), f.phone("other-phone-1"), f.phone("my-phone-1")
		f.unlink(lost, other)
		del(f, lost.device, mine)
		f.alive(lost, 200)
		f.alive(other, 200)
		f.wantReport(other, 204)
		f.wantUnsure(1)
	})
	t.Run("two sign-ins, one phone", func(t *testing.T) {
		f := newLockFixture(t)
		lost, other, mine := f.phone("lost-phone-1"), f.phone("other-phone-1"), f.phone("my-phone-1")
		f.unlink(lost)
		f.exec(`DELETE FROM devices WHERE id = $1`, other.device)
		del(f, lost.device, mine)
		f.alive(lost, 200)
		f.alive(other, 200)
		f.wantUnsure(1)
	})
	t.Run("the caller's own", func(t *testing.T) {
		f := newLockFixture(t)
		mine, other := f.phone("my-phone-1"), f.phone("other-phone-1")
		f.unlink(mine)
		old := mine.device
		mine.device = "" // an app that does not name its device
		del(f, old, mine)
		f.alive(mine, 200)
		f.alive(other, 200)
		f.wantUnsure(0)
	})
	t.Run("the caller and another", func(t *testing.T) {
		f := newLockFixture(t)
		mine, lost := f.phone("my-phone-1"), f.phone("lost-phone-1")
		f.exec(`DELETE FROM devices WHERE id = $1`, mine.device)
		mine.device = ""
		f.unlink(lost)
		del(f, lost.device, mine)
		f.alive(mine, 200)
		f.alive(lost, 200)
		f.wantUnsure(1)
	})
	t.Run("leftover device without a sign-in", func(t *testing.T) {
		f := newLockFixture(t)
		old, mine := f.phone("old-phone-1"), f.phone("my-phone-1")
		f.unlink(old)
		f.exec(`DELETE FROM refresh_sessions WHERE family_id = $1`, old.family)
		del(f, old.device, mine)
		f.alive(mine, 200)
		f.wantUnsure(0)
	})
}

// hijackHook runs before when the WebSocket handshake takes the connection over:
// after the handler's own check of the sign-in, before the socket is registered.
type hijackHook struct {
	http.ResponseWriter
	before func()
}

func (h hijackHook) Hijack() (net.Conn, *bufio.ReadWriter, error) {
	h.before()
	return h.ResponseWriter.(http.Hijacker).Hijack()
}

func TestSignOutWhileAStreamConnects(t *testing.T) {
	for _, name := range []string{"family", "admin"} {
		t.Run(name, func(t *testing.T) {
			f := newLockFixture(t)
			lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
			handler := f.srv.Stream
			if name == "admin" {
				f.exec(`UPDATE users SET platform_admin = true WHERE id = $1`, f.c)
				handler = f.srv.AdminStream
			}
			var before func()
			ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				handler(hijackHook{w, before}, r)
			}))
			t.Cleanup(ts.Close)
			first := func(p *lockPhone) (string, error) {
				ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
				defer cancel()
				conn, _, err := websocket.Dial(ctx, "ws"+strings.TrimPrefix(ts.URL, "http"), &websocket.DialOptions{
					HTTPHeader: http.Header{"Authorization": []string{"Bearer " + p.access}}})
				if err != nil {
					t.Fatal(err)
				}
				defer conn.CloseNow()
				_, data, err := conn.Read(ctx)
				if ctx.Err() != nil {
					t.Fatal("the socket stayed open without a word")
				}
				return string(data), err
			}
			before = func() {}
			if got, err := first(mine); err != nil || !strings.Contains(got, "welcome") {
				t.Fatalf("live sign-in: %q %v", got, err)
			}
			before = func() {
				if n, err := f.srv.signOutSessions(context.Background(), []string{lost.family}, endedByUser); err != nil || n != 1 {
					t.Errorf("sign-out: %d %v", n, err)
				}
			}
			if got, err := first(lost); err == nil {
				t.Fatalf("a signed-out phone received %q", got)
			}
		})
	}
}

func TestNoTokenWithoutItsSignIn(t *testing.T) {
	f := newLockFixture(t)
	user := models.User{ID: f.c}
	for _, jti := range []string{"no-such-token", ""} {
		w := httptest.NewRecorder()
		if _, ok := f.srv.mintTokens(w, user, jti, ""); ok || w.Code != 503 {
			t.Fatalf("jti %q: issued=%v, status %d", jti, ok, w.Code)
		}
	}
	p := f.phone("phone-aaaa")
	c, err := f.srv.TM.Parse(p.refresh, auth.RefreshToken)
	if err != nil {
		t.Fatal(err)
	}
	pair, ok := f.srv.mintTokens(httptest.NewRecorder(), user, c.ID, "")
	if !ok {
		t.Fatal("no token for a live sign-in")
	}
	if a, err := f.srv.TM.Parse(pair.AccessToken, auth.AccessToken); err != nil || a.SessionID != p.family {
		t.Fatalf("sid %v, %v", a, err)
	}
}

// The install in the header, which the sign-in is tied to, wins over the body.
func TestRegisterDeviceUsesTheInstallOfTheSignIn(t *testing.T) {
	f := newLockFixture(t)
	mine := f.phone("my-phone-1")
	lost := &lockPhone{install: "lost-phone-1"}
	code, _ := f.login(lost, "typed")
	f.want("sign-in", code, 200)
	code, out := f.call("POST", "/devices", lost, true, map[string]any{"platform": "android", "name": "x", "install_id": mine.install})
	f.want("register", code, 201) // not my phone's row
	lost.device, lost.key = out["id"].(string), out["ingest_key"].(string)
	f.want("devices of the sign-in", f.count(`SELECT count(*) FROM devices WHERE id = $1 AND install_id = 'lost-phone-1'`, lost.device), 1)
	f.wantReport(mine, 204)
	code, _ = f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
	f.want("revoke", code, 204)
	f.lockedOut(lost)

	// Apps from before the header name the install in the body only.
	r := chi.NewRouter()
	r.Post("/devices", f.srv.RegisterDevice)
	code, out = callAs(t, r, "POST", "/devices", f.c, mine.family, map[string]any{"platform": "android", "name": "x", "install_id": "body-only-1"})
	f.want("register without the header", code, 201)
	f.want("install from the body", f.count(`SELECT count(*) FROM devices WHERE id = $1 AND install_id = 'body-only-1'`, out["id"]), 1)
}

const dropKey = `UPDATE refresh_sessions SET client_key = NULL WHERE family_id = $1`

// The reverse of an unlinked phone: the device names its install, the sign-in does
// not (made by a password or two-factor change before 0.26.51).
func TestSignOutWhenTheSignInHasNoInstall(t *testing.T) {
	revoke := func(f *lockFixture, p, by *lockPhone) {
		t.Helper()
		code, _ := f.call("DELETE", "/auth/sessions/"+p.family, by, true, nil)
		f.want("revoke", code, 204)
	}
	// rekeyed also has the closed sign-in from before the password change.
	rekeyed := func(f *lockFixture, p *lockPhone) {
		t.Helper()
		f.exec(dropKey, p.family)
		f.exec(`INSERT INTO refresh_sessions (jti, family_id, user_id, expires_at, revoked_at, client_key, user_agent)
			VALUES ('pre-'||$1::text, 'pre-'||$1::text, $1::uuid, now() + interval '1 day', now(), $2, 'Dart/3.5 (dart:io)')`, f.c, p.install)
	}
	t.Run("revoke", func(t *testing.T) {
		f := newLockFixture(t)
		lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		f.exec(dropKey, lost.family)
		revoke(f, lost, mine)
		f.wantReport(lost, 401)
		f.wantReport(mine, 204)
		f.wantUnsure(0)
	})
	t.Run("revoke, two such phones", func(t *testing.T) {
		f := newLockFixture(t)
		lost, other, mine := f.phone("lost-phone-1"), f.phone("other-phone-1"), f.phone("my-phone-1")
		f.exec(dropKey, lost.family)
		f.exec(dropKey, other.family)
		revoke(f, lost, mine)
		f.wantReport(other, 204)
		f.wantUnsure(1)
	})
	t.Run("revoke, phone with a closed sign-in", func(t *testing.T) {
		f := newLockFixture(t)
		lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		rekeyed(f, lost)
		revoke(f, lost, mine)
		f.wantUnsure(1)
		// It turns up: now it is known.
		f.wantReport(lost, 204)
		code, out := f.doRefresh(lost)
		if code != 401 || out["code"] != "signed_out" {
			t.Fatalf("refresh: %d %v", code, out)
		}
		f.lockedOut(lost)
		f.wantReport(mine, 204)
	})
	t.Run("delete device", func(t *testing.T) {
		f := newLockFixture(t)
		lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		f.exec(dropKey, lost.family)
		code, _ := f.call("DELETE", "/devices/"+lost.device, mine, true, nil)
		f.want("delete", code, 204)
		f.alive(lost, 401)
		f.alive(mine, 200)
		f.wantUnsure(0)
	})
	t.Run("delete device, phone with a closed sign-in", func(t *testing.T) {
		f := newLockFixture(t)
		lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
		rekeyed(f, lost)
		code, _ := f.call("DELETE", "/devices/"+lost.device, mine, true, nil)
		f.want("delete", code, 204)
		f.alive(lost, 200)
		f.wantUnsure(1)
	})
	t.Run("delete another device", func(t *testing.T) {
		f := newLockFixture(t)
		gone, other, mine := f.phone("gone-phone-1"), f.phone("other-phone-1"), f.phone("my-phone-1")
		f.exec(dropKey, other.family)
		code, _ := f.call("DELETE", "/devices/"+gone.device, mine, true, nil)
		f.want("delete", code, 204)
		f.alive(gone, 401)
		f.alive(other, 200)
		f.wantReport(other, 204)
		f.wantUnsure(0)
	})
}

// Several rows with one push address are one phone. Signing out its stale sign-in
// must not stop it while it is in use.
func TestSignOutSparesThePhoneInUseWithTheSamePushAddress(t *testing.T) {
	for _, col := range []string{"push_token", "unifiedpush_endpoint"} {
		address := func(f *lockFixture, p *lockPhone) {
			f.exec(`UPDATE devices SET `+col+` = 'https://push.example/same' WHERE id = $1`, p.device)
		}
		t.Run(col+", reinstalled app", func(t *testing.T) {
			f := newLockFixture(t)
			stale, used, mine := f.phone("stale-install-1"), f.phone("used-install-1"), f.phone("my-phone-1")
			address(f, stale)
			address(f, used)
			code, _ := f.call("DELETE", "/auth/sessions/"+stale.family, mine, true, nil)
			f.want("revoke", code, 204)
			f.wantReport(stale, 401)
			f.wantReport(used, 204)
			f.wantUnsure(0)
		})
		for _, how := range []string{"revoke", "logout"} {
			t.Run(col+", row without install, "+how, func(t *testing.T) {
				f := newLockFixture(t)
				old, used, other := f.phone("old-row-1"), f.phone("used-install-1"), f.phone("no-device-1")
				address(f, old)
				address(f, used)
				f.unlink(old)
				f.exec(`DELETE FROM refresh_sessions WHERE family_id = $1`, old.family)
				f.exec(`DELETE FROM devices WHERE id = $1`, other.device)
				other.device = ""
				var code int
				if how == "revoke" {
					code, _ = f.call("DELETE", "/auth/sessions/"+other.family, used, true, nil)
					f.want(how, code, 204)
				} else {
					code, _ = f.call("POST", "/auth/logout", other, true, nil)
					f.want(how, code, 200)
				}
				f.wantReport(used, 204)
				f.wantReport(old, 204)
				f.wantUnsure(0)
			})
		}
	}
}

// A corrected email address stops the reporting keys, but not the alerts; a phone
// that was signed out stays silent. A new password stops both.
func TestAdminCredentialChangeAndPushes(t *testing.T) {
	for _, how := range []string{"email", "password"} {
		t.Run(how, func(t *testing.T) {
			f := newLockFixture(t)
			lost, used, mine := f.phone("lost-phone-1"), f.phone("used-phone-1"), f.phone("my-phone-1")
			f.exec(`UPDATE devices SET unifiedpush_endpoint = 'https://push.example/' || id WHERE user_id = $1`, f.c)
			code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
			f.want("revoke", code, 204)
			r := chi.NewRouter()
			r.Patch("/users/{id}", f.srv.AdminUpdateUser)
			r.Patch("/users/{id}/password", f.srv.AdminResetUserPassword)
			pushed := 2
			if how == "email" {
				code, _ = callAs(t, r, "PATCH", "/users/"+f.c, f.a, "", map[string]any{"email": "new-" + f.email})
			} else {
				pushed = 0
				code, _ = callAs(t, r, "PATCH", "/users/"+f.c+"/password", f.a, "", map[string]any{"password": "another-long-password"})
			}
			f.want("change", code, 200)
			f.wantReport(used, 401)
			f.want("phones that get pushes", f.count(`SELECT count(*) FROM devices d WHERE d.user_id = $1 AND `+pushCapableDeviceSQL, f.c), pushed)
			f.want("signed-out phone gets pushes", f.count(`SELECT count(*) FROM devices d WHERE d.id = $1 AND `+pushCapableDeviceSQL, lost.device), 0)
		})
	}
}
