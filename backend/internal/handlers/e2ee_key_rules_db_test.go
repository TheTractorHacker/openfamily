package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5/pgxpool"

	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/e2ee"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
)

// What each kind of key may do, and what replacing all keys of an account needs. Needs TEST_DATABASE_URL.

// readOnlyKeys registers one web, one service and one recovery key for A next to the phone a.
func readOnlyKeys(t *testing.T, e *circleEnv, a *tdev) map[string]*tdev {
	t.Helper()
	out := map[string]*tdev{}
	for _, k := range []string{"web", "service", "recovery"} {
		d := newTDev(t, e.ids["A"])
		act := e2ee.ActRegister
		if k == "recovery" {
			act = e2ee.ActRecovery
		}
		e.mustCode("A", "POST", "/e2ee/devices", regBody(t, d, k, a, act, false), 201)
		out[k] = d
	}
	return out
}

func TestE2EEOnlyPhonesActForACircleAndItsKeys(t *testing.T) {
	e := newE2EEEnv(t)
	c := e.createCircle("A", "Kinds", "B")
	a, b := newTDev(t, e.ids["A"]), newTDev(t, e.ids["B"])
	e.register("A", a)
	e.register("B", b)
	key := bytes.Repeat([]byte{5}, 32)
	e.mustCode("A", "POST", "/circles/"+c+"/e2ee/enable", epochBody(t, e2ee.ActEnable, c, 1, a, mkWrap(t, c, 1, a, a, key), mkWrap(t, c, 1, a, b, key)), 200)
	keys := readOnlyKeys(t, e, a)

	for kind, k := range keys {
		// Publishing a circle key.
		next := epochBody(t, e2ee.ActEpoch, c, 2, k, mkWrap(t, c, 2, a, a, key))
		if code, m, raw := e.do("A", "POST", "/circles/"+c+"/e2ee/epoch", next); code != 403 || m["code"] != codeKeyKind {
			t.Errorf("%s key published an epoch: %d %s", kind, code, raw)
		}
		// Passing a circle key on to another member.
		if code, _, raw := e.do("A", "POST", "/circles/"+c+"/e2ee/wraps", map[string]any{"epoch": 1, "wraps": []any{mkWrap(t, c, 1, k, b, key)}}); code != 400 {
			t.Errorf("%s key wrapped the circle key for a member: %d %s", kind, code, raw)
		}
		// Approving a phone.
		waiting := newTDev(t, e.ids["B"])
		e.sql(`UPDATE device_keys SET revoked_at = now() WHERE user_id = $1`, e.ids["B"])
		e.mustCode("B", "POST", "/e2ee/devices", regBody(t, waiting, "device", nil, e2ee.ActReset, true), 201)
		body := simpleAction(t, e2ee.ActApprove, k, c, 0, waiting.id, waiting.fp)
		body["device_id"] = waiting.id
		if code, m, raw := e.do("A", "POST", "/circles/"+c+"/e2ee/approvals", body); code != 403 || m["code"] != codeKeyKind {
			t.Errorf("%s key approved a phone: %d %s", kind, code, raw)
		}
		// Removing the phone.
		if code, m, raw := e.do("A", "DELETE", "/e2ee/devices/"+a.id, simpleAction(t, e2ee.ActRevoke, k, "", 0, a.id, a.fp)); code != 403 || m["code"] != codeKeyKind {
			t.Errorf("%s key revoked the phone: %d %s", kind, code, raw)
		}
		// Adding a phone: the recovery phrase may (that is what it is for), a read-only key may not.
		added := newTDev(t, e.ids["A"])
		want := 403
		if kind == "recovery" {
			want = 201
		}
		if code, _, raw := e.do("A", "POST", "/e2ee/devices", regBody(t, added, "device", k, e2ee.ActRegister, false)); code != want {
			t.Errorf("%s key added a phone: %d (want %d) %s", kind, code, want, raw)
		}
		if kind == "recovery" {
			// ... and it hands the circle key to its owner's own new phone.
			e.mustCode("A", "POST", "/circles/"+c+"/e2ee/wraps", map[string]any{"epoch": 1, "wraps": []any{mkWrap(t, c, 1, k, added, key)}}, 200)
		} else if code, _, _ := e.do("A", "POST", "/circles/"+c+"/e2ee/wraps", map[string]any{"epoch": 1, "wraps": []any{mkWrap(t, c, 1, k, a, key)}}); code != 400 {
			t.Errorf("%s key wrapped the circle key: %d", kind, code)
		}
		// Every key may retire itself (signing out of the web viewer, unlinking a bridge).
		e.mustCode("A", "DELETE", "/e2ee/devices/"+k.id, simpleAction(t, e2ee.ActRevoke, k, "", 0, k.id, k.fp), 200)
	}
	// The phone still can do all of it.
	e.mustCode("A", "POST", "/circles/"+c+"/e2ee/epoch", epochBody(t, e2ee.ActEpoch, c, 2, a, mkWrap(t, c, 2, a, a, key)), 200)
}

func (e *circleEnv) sql(q string, args ...any) {
	e.t.Helper()
	if _, err := e.pool.Exec(context.Background(), q, args...); err != nil {
		e.t.Fatal(err)
	}
}

func TestE2EEResetOfLiveKeysNeedsThePassword(t *testing.T) {
	e := newE2EEEnv(t)
	a := newTDev(t, e.ids["A"])
	e.register("A", a)
	fresh := newTDev(t, e.ids["A"])
	alive := func() bool {
		var n int
		_ = e.pool.QueryRow(context.Background(), `SELECT count(*) FROM device_keys WHERE device_id = $1 AND revoked_at IS NULL`, a.id).Scan(&n)
		return n == 1
	}
	body := regBody(t, fresh, "device", nil, e2ee.ActReset, true)
	// An app that sends no password (an older version): a clear answer, and nothing changed.
	delete(body, "password")
	code, m, raw := e.do("A", "POST", "/e2ee/devices", body)
	if code != 400 || m["code"] != codeResetConfirm || !strings.Contains(string(raw), "update Orbitly") || !alive() {
		t.Fatalf("reset without a password: %d %s alive=%v", code, raw, alive())
	}
	body["password"] = "not it"
	if code, _, raw := e.do("A", "POST", "/e2ee/devices", body); code != 400 || !strings.Contains(string(raw), "password is incorrect") || !alive() {
		t.Fatalf("reset with a wrong password: %d %s", code, raw)
	}
	// Two-factor on: the code is needed too.
	secret, _, err := auth.GenerateTOTPSecret("Orbitly", "a@example.com")
	if err != nil {
		t.Fatal(err)
	}
	e.sql(`UPDATE users SET totp_enabled = true, totp_secret = $2 WHERE id = $1`, e.ids["A"], secret)
	body["password"] = e2eeTestPassword
	if code, _, raw := e.do("A", "POST", "/e2ee/devices", body); code != 400 || !strings.Contains(string(raw), "totp_code is required") || !alive() {
		t.Fatalf("reset without the two-factor code: %d %s", code, raw)
	}
	e.sql(`UPDATE users SET totp_enabled = false, totp_secret = NULL WHERE id = $1`, e.ids["A"])
	e.mustCode("A", "POST", "/e2ee/devices", body, 201)
	if alive() {
		t.Fatal("a confirmed reset must replace the old key")
	}
	// Without a live key there is nothing to protect: no password is asked for.
	e.mustCode("A", "DELETE", "/e2ee/devices/"+fresh.id, simpleAction(t, e2ee.ActRevoke, fresh, "", 0, fresh.id, fresh.fp), 200)
	again := regBody(t, newTDev(t, e.ids["A"]), "device", nil, e2ee.ActReset, true)
	delete(again, "password")
	e.mustCode("A", "POST", "/e2ee/devices", again, 201)
}

// The password check runs before the transaction, so a reset never needs a second connection while it holds one.
func TestE2EEResetNeedsOnlyOneDatabaseConnection(t *testing.T) {
	e := newE2EEEnv(t)
	e.register("A", newTDev(t, e.ids["A"]))
	cfg, err := pgxpool.ParseConfig(os.Getenv("TEST_DATABASE_URL"))
	if err != nil {
		t.Fatal(err)
	}
	cfg.MaxConns = 1
	one, err := pgxpool.NewWithConfig(context.Background(), cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer one.Close()
	srv := &Server{Pool: one, hub: newHub()}
	body, _ := json.Marshal(regBody(t, newTDev(t, e.ids["A"]), "device", nil, e2ee.ActReset, true))
	ctx, cancel := context.WithTimeout(middleware.ContextWithClaims(context.Background(), &auth.Claims{UserID: e.ids["A"]}), 20*time.Second)
	defer cancel()
	rec := httptest.NewRecorder()
	srv.E2EERegisterDevice(rec, httptest.NewRequest("POST", "/e2ee/devices", bytes.NewReader(body)).WithContext(ctx))
	if rec.Code != 201 {
		t.Fatalf("reset with one connection: %d %s", rec.Code, rec.Body)
	}
}

// Phones check the past of a circle's keys too: the state serves the public record of a removed phone that added the
// current one, and of a publisher who left.
func TestE2EECircleStateServesFormerKeys(t *testing.T) {
	e := newE2EEEnv(t)
	c := e.createCircle("A", "Former", "B", "C")
	other := e.createCircle("A", "Other", "D")
	a, b, cc, d := newTDev(t, e.ids["A"]), newTDev(t, e.ids["B"]), newTDev(t, e.ids["C"]), newTDev(t, e.ids["D"])
	e.register("A", a)
	e.register("B", b)
	e.register("C", cc)
	e.register("D", d)
	e.sql(`UPDATE circle_members SET role = 'admin' WHERE circle_id = $1 AND user_id = $2`, c, e.ids["C"])
	key := bytes.Repeat([]byte{6}, 32)
	e.mustCode("C", "POST", "/circles/"+c+"/e2ee/enable", epochBody(t, e2ee.ActEnable, c, 1, cc, mkWrap(t, c, 1, cc, cc, key), mkWrap(t, c, 1, cc, b, key)), 200)
	b2 := newTDev(t, e.ids["B"])
	e.mustCode("B", "POST", "/e2ee/devices", regBody(t, b2, "device", b, e2ee.ActRegister, false), 201)
	e.mustCode("B", "DELETE", "/e2ee/devices/"+b.id, simpleAction(t, e2ee.ActRevoke, b2, "", 0, b.id, b.fp), 200)
	e.mustCode("A", "DELETE", "/circles/"+c+"/members/"+e.ids["C"], nil, 200)

	st := e.mustCode("A", "GET", "/circles/"+c+"/e2ee", nil, 200)
	got := map[string]map[string]any{}
	for _, x := range st["former_devices"].([]any) {
		m := x.(map[string]any)
		got[m["device_id"].(string)] = m
	}
	if len(got) != 2 || got[b.id] == nil || got[cc.id] == nil {
		t.Fatalf("former devices: %v", got)
	}
	if got[b.id]["revoked_at"] == nil || got[b.id]["label"] != "" || got[cc.id]["label"] != "" || got[cc.id]["ed25519_pub"] != b64s(cc.ed) {
		t.Fatalf("former records: %v", got)
	}
	ep := st["epochs"].([]any)[0].(map[string]any)
	var seq int64
	if err := e.pool.QueryRow(context.Background(), `SELECT seq FROM e2ee_log WHERE circle_id = $1 AND action = 5`, c).Scan(&seq); err != nil || int64(ep["log_seq"].(float64)) != seq {
		t.Fatalf("epoch log_seq %v, want %d (%v)", ep["log_seq"], seq, err)
	}
	if f := e.mustCode("A", "GET", "/circles/"+other+"/e2ee", nil, 200)["former_devices"].([]any); len(f) != 0 {
		t.Fatalf("another circle's keys leaked: %v", f)
	}
}
