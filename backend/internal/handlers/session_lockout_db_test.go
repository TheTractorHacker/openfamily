package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/go-chi/chi/v5"

	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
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

// Apps up to 0.26.50 do not say who entered the password.
func TestRevokedPhoneWithOlderApp(t *testing.T) {
	f := newLockFixture(t)
	lost, mine := f.phone("lost-phone-1"), f.phone("my-phone-1")
	code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
	f.want("revoke", code, 204)
	code, _ = f.doRefresh(lost)
	f.want("refresh", code, 401)
	for i := 0; i < 2; i++ { // two parts of the app at the same moment
		code, _ = f.login(lost, "")
		f.want("automatic sign-in", code, 401)
	}
	later := func() {
		f.exec(`UPDATE sign_in_locks SET refused_at = now() - interval '5 seconds' WHERE user_id = $1`, f.c)
	}
	// The refusal never arrived and the app starts over: it presents its dead token first and is refused again.
	later()
	code, _ = f.doRefresh(lost)
	f.want("refresh", code, 401)
	code, _ = f.login(lost, "")
	f.want("automatic sign-in after a lost answer", code, 401)
	// It got the answer, deleted the password, and somebody types it.
	later()
	code, _ = f.login(lost, "")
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

// A phone registered before install ids existed is not linked to its session.
func TestRevokeStopsUnlinkedPhoneAndOthersResume(t *testing.T) {
	f := newLockFixture(t)
	lost, other, mine := f.phone("lost-phone-1"), f.phone("other-phone-1"), f.phone("my-phone-1")
	f.exec(`UPDATE devices SET install_id = '' WHERE id IN ($1, $2)`, lost.device, other.device)
	code, _ := f.call("DELETE", "/auth/sessions/"+lost.family, mine, true, nil)
	f.want("revoke", code, 204)
	f.wantReport(lost, 401)
	f.wantReport(mine, 204)
	f.wantReport(other, 401) // cannot be told apart from the lost one ...
	f.exec(`UPDATE refresh_sessions SET client_key = 'other-phone-1' WHERE family_id = $1`, other.family)
	f.srv.dropUserSockets(f.c)
	if err := middleware.LinkDeviceInstall(context.Background(), f.pool, f.c, other.device, other.install, other.family); err != nil {
		t.Fatal(err)
	}
	f.wantReport(other, 204) // ... until its app is opened
	// The revoked session cannot do the same.
	if err := middleware.LinkDeviceInstall(context.Background(), f.pool, f.c, lost.device, lost.install, lost.family); err != nil {
		t.Fatal(err)
	}
	f.wantReport(lost, 401)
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
