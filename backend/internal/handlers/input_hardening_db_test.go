package handlers

import (
	"context"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
)

// ---- map style ----

func TestStoredMapStyleWithInvalidHostIsIgnored(t *testing.T) {
	e := adminOpsEnv(t)
	ctx := context.Background()
	t.Cleanup(func() { _, _ = e.pool.Exec(ctx, `UPDATE app_theme_settings SET map_style_url = '' WHERE id = 1`) })
	e.srv.MapStyleURL = "https://env.example.com/style.json"
	for _, v := range []string{"https://x;sandbox/s", "https://x.test'/s"} {
		if _, err := e.pool.Exec(ctx, `UPDATE app_theme_settings SET map_style_url = $1 WHERE id = 1`, v); err != nil {
			t.Fatal(err)
		}
		if got := e.srv.EffectiveMapStyleURL(ctx); got != e.srv.MapStyleURL {
			t.Errorf("stored %q is still served: %q", v, got)
		}
		e.mustCode("A", "PUT", "/api/admin/settings/map-style", map[string]string{"map_style_url": v}, 400)
	}
}

// ---- Dawarich ----

type dawarichListener struct {
	url  string
	keys atomic.Pointer[[]string]
}

func (l *dawarichListener) seen() []string {
	if p := l.keys.Load(); p != nil {
		return *p
	}
	return nil
}

func newDawarichListener(t *testing.T, reply func(w http.ResponseWriter, r *http.Request)) *dawarichListener {
	l := &dawarichListener{}
	ts := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if a := r.Header.Get("Authorization"); a != "" {
			next := append(append([]string{}, l.seen()...), a)
			l.keys.Store(&next)
		}
		reply(w, r)
	}))
	t.Cleanup(ts.Close)
	l.url = ts.URL
	return l
}

func reply200(w http.ResponseWriter, _ *http.Request) { w.WriteHeader(200) }

func TestDawarichKeyStaysWithItsAddress(t *testing.T) {
	e := newDawarichTestEnv(t, func(string) int { return 200 })
	e.route("POST", "/admin/dawarich/test", e.srv.AdminTestDawarich)
	a, b := newDawarichListener(t, reply200), newDawarichListener(t, reply200)
	put := func(base, local, key string, want int) string {
		t.Helper()
		_, _, raw := e.do("A", "PUT", "/admin/dawarich", map[string]any{"base_url": base, "local_url": local, "api_key": key})
		e.mustCode("A", "PUT", "/admin/dawarich", map[string]any{"base_url": base, "local_url": local, "api_key": key}, want)
		return string(raw)
	}
	put(a.url, "", "KEY-A", 200)

	// Same address (any path or spelling), blank key: kept.
	put(a.url+"/dawarich/", "", "", 200)
	if got := e.row().APIKey; got != "KEY-A" {
		t.Fatalf("key after a same-address save: %q", got)
	}
	put(a.url, "", "", 200)

	// Another host or port, as main or as local address, needs the key again.
	if msg := put(b.url, "", "", 400); !strings.Contains(msg, "API key again") {
		t.Errorf("message: %s", msg)
	}
	put(a.url, b.url, "", 400)
	if got := e.row(); got.BaseURL != a.url || got.LocalURL != "" || got.APIKey != "KEY-A" {
		t.Fatalf("a refused save changed the settings: %+v", got)
	}
	put(b.url, "", "KEY-B", 200)
	e.mustCode("A", "POST", "/admin/dawarich/test", nil, 200)
	for _, k := range b.seen() {
		if k != "Bearer KEY-B" {
			t.Errorf("the new address received %q", k)
		}
	}
	if len(b.seen()) == 0 {
		t.Error("the re-entered key was not used")
	}
}

func TestDawarichPersonKeyStaysWithItsAddress(t *testing.T) {
	e := newDawarichTestEnv(t, func(string) int { return 200 })
	e.route("PUT", "/admin/dawarich/users/{id}", e.srv.AdminPutDawarichUser)
	a, b := newDawarichListener(t, reply200), newDawarichListener(t, reply200)
	ctx := context.Background()
	saveURL := func(base, local, key string) {
		t.Helper()
		e.mustCode("A", "PUT", "/admin/dawarich", map[string]any{"base_url": base, "local_url": local, "api_key": key, "enabled": true}, 200)
	}
	savePerson := func(key string) {
		t.Helper()
		code, _, raw := e.do("A", "PUT", "/admin/dawarich/users/"+e.ids["B"], map[string]any{"api_key": key, "enabled": true, "backfill_days": 1})
		if code != 200 {
			t.Fatalf("map person: %d %s", code, raw)
		}
	}
	ago := 30 * time.Minute
	sync := func() {
		t.Helper()
		ago -= time.Minute
		e.fix("B", ago)
		e.srv.syncDawarichOnce(ctx, true)
	}
	saveURL(a.url, "", "MAIN")
	savePerson("PERSON-B")
	sync()
	if n := len(a.seen()); n != 1 {
		t.Fatalf("the first address got %d deliveries, want 1", n)
	}

	saveURL(b.url, "", "MAIN2")
	sync()
	savePerson("") // a save without a key does not release it either
	sync()
	if got := b.seen(); len(got) != 0 {
		t.Fatalf("the new address received stored keys: %q", got)
	}
	var lastErr string
	if err := e.pool.QueryRow(ctx, `SELECT last_error FROM dawarich_user_map WHERE user_id = $1`, e.ids["B"]).Scan(&lastErr); err != nil || !strings.Contains(lastErr, "API key again") {
		t.Fatalf("last_error = %q, %v", lastErr, err)
	}

	// Back to the first address: the key was kept and works, nothing is lost.
	saveURL(a.url, "", "MAIN")
	sync()
	if n := len(a.seen()); n != 2 {
		t.Fatalf("back at the first address: %d deliveries, want 2", n)
	}
	// Entered again for the new address: used there.
	saveURL(b.url, "", "MAIN2")
	savePerson("PERSON-B2")
	sync()
	if got := b.seen(); len(got) != 1 || got[0] != "Bearer PERSON-B2" {
		t.Fatalf("after entering it again: %q", got)
	}
}

func TestDawarichRedirectsAreNotFollowed(t *testing.T) {
	e := newDawarichTestEnv(t, func(string) int { return 200 })
	e.route("POST", "/admin/dawarich/test", e.srv.AdminTestDawarich)
	var hitsB atomic.Int64
	b2 := newDawarichListener(t, func(w http.ResponseWriter, _ *http.Request) { hitsB.Add(1); w.WriteHeader(200) })
	a := newDawarichListener(t, func(w http.ResponseWriter, r *http.Request) {
		http.Redirect(w, r, b2.url+r.URL.Path, http.StatusPermanentRedirect)
	})
	e.mustCode("A", "PUT", "/admin/dawarich", map[string]any{"base_url": a.url, "api_key": "KEY", "enabled": true, "send_unmapped": true, "backfill_days": 1}, 200)
	code, _, raw := e.do("A", "POST", "/admin/dawarich/test", nil)
	if code != http.StatusBadGateway || !strings.Contains(string(raw), "redirect to "+b2.url) {
		t.Errorf("test connection: %d %s", code, raw)
	}
	e.fix("B", 5*time.Minute)
	e.srv.syncDawarichOnce(context.Background(), true)
	if hitsB.Load() != 0 || len(b2.seen()) != 0 {
		t.Errorf("the redirect target was contacted %d times, keys %q", hitsB.Load(), b2.seen())
	}
	if r := e.row(); !strings.Contains(r.LastError, "redirect to "+b2.url) {
		t.Errorf("last_error = %q", r.LastError)
	}
}

func TestDawarichClientRefusesMetadataAddresses(t *testing.T) {
	for _, u := range []string{"http://169.254.169.254/", "http://[::ffff:169.254.169.254]/", "http://100.100.100.200/"} {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		req, _ := http.NewRequestWithContext(ctx, http.MethodGet, u, nil)
		resp, err := dawarichClient.Do(req)
		cancel()
		if err == nil {
			resp.Body.Close()
		}
		if err == nil || !strings.Contains(err.Error(), "not allowed") {
			t.Errorf("%s: %v", u, err)
		}
	}
}

func TestDawarichOrigin(t *testing.T) {
	for _, same := range [][2]string{
		{"https://d.example.com", "HTTPS://D.example.com:443/path"}, {"http://10.0.0.2", "http://10.0.0.2:80"},
	} {
		if dawarichOrigin(same[0]) != dawarichOrigin(same[1]) {
			t.Errorf("%v should be the same place", same)
		}
	}
	for _, diff := range [][2]string{
		{"https://d.example.com", "http://d.example.com"}, {"http://10.0.0.2", "http://10.0.0.2:3000"}, {"https://a.example", "https://b.example"},
	} {
		if dawarichOrigin(diff[0]) == dawarichOrigin(diff[1]) {
			t.Errorf("%v should differ", diff)
		}
	}
}

// ---- webhook setup ----

func TestWebhookRefusalSaysTheSameForUnknownAndInternalHosts(t *testing.T) {
	e := newHAEnv(t)
	c1 := e.createCircle("A", "HAnames", "B")
	_, id := e.mint("A", []string{c1}, "events", "presence")
	msg := func(u string) string {
		t.Helper()
		m := e.mustCode("A", "PATCH", "/integrations/ha/tokens/"+id, map[string]any{"webhook_url": u}, 400)
		return m["error"].(string)
	}
	const unknown, internal = "http://no-such-host.invalid/x", "http://localhost/x"
	if a, b := msg(unknown), msg(internal); a != b {
		t.Errorf("a member can tell them apart:\n %s\n %s", a, b)
	}
	if _, err := e.pool.Exec(context.Background(), `UPDATE users SET platform_admin = true WHERE id = $1`, e.ids["A"]); err != nil {
		t.Fatal(err)
	}
	if a, b := msg(unknown), msg(internal); a == b || !strings.Contains(a, "does not resolve") {
		t.Errorf("a server administrator needs the exact reason:\n %s\n %s", a, b)
	}
}

// ---- compat ----

func TestCompatShowsServerVersionOnlyWhenSignedIn(t *testing.T) {
	s := &Server{BuildVersion: "v9.9.9-test", TM: auth.NewTokenManager("compat-test-secret-0123456789abcdef", time.Hour, time.Hour)}
	tok, err := s.TM.IssueAccess("00000000-0000-4000-8000-000000000001", "", 0)
	if err != nil {
		t.Fatal(err)
	}
	get := func(authz string) (map[string]any, string) {
		req := httptest.NewRequest(http.MethodGet, "/compat", nil)
		req.Header.Set("X-App-Version", "0.20.0")
		if authz != "" {
			req.Header.Set("Authorization", authz)
		}
		rec := httptest.NewRecorder()
		s.GetCompat(rec, req)
		if rec.Code != 200 {
			t.Fatalf("%q: %d", authz, rec.Code)
		}
		var m map[string]any
		_ = json.Unmarshal(rec.Body.Bytes(), &m)
		return m, rec.Body.String()
	}
	for _, a := range []string{"", "Bearer junk", "Basic x"} {
		m, raw := get(a)
		if strings.Contains(raw, "v9.9.9-test") {
			t.Errorf("Authorization %q: version shown: %s", a, raw)
		}
		// What apps use from the probe is still there.
		for _, k := range []string{"features", "min_supported_version", "status"} {
			if _, ok := m[k]; !ok {
				t.Errorf("%q missing: %s", k, raw)
			}
		}
	}
	if m, raw := get("Bearer " + tok); m["server_version"] != "v9.9.9-test" {
		t.Errorf("signed in: %s", raw)
	}
}

// ---- alerts ----

func TestAlertNoteWithNULIsStillSent(t *testing.T) {
	req := httptest.NewRequest(http.MethodPost, "/alerts/sos", strings.NewReader(`{"note":"help\u0000 me"}`))
	_, note, msg := decodeAlertRequest(req)
	if msg != "" || note != "help me" {
		t.Fatalf("note %q, message %q", note, msg)
	}
}

// ---- places ----

func TestPlaceWithMalformedCircleIsAClientError(t *testing.T) {
	e := newCircleEnv(t)
	e.route("POST", "/family/places", e.srv.CreatePlace)
	e.createCircle("A", "Places") // A has a circle and no family
	code, _, raw := e.do("A", "POST", "/family/places", map[string]any{
		"name": "Spot", "lat": 47.5, "lon": 8.0, "radius_meters": 200.0, "circle_id": "x"})
	if code < 400 || code >= 500 {
		t.Errorf("got %d: %s", code, raw)
	}
}

// ---- sign-up form ----

// The form reaches Register without passing the JSON body check of the router.
func TestRegisterRefusesNUL(t *testing.T) {
	e := newCircleEnv(t)
	for _, b := range []map[string]string{
		{"email": "nul-name@example.com", "name": "a\x00b", "password": "Zzzzzzzz1!"},
		{"email": "nul\x00mail@example.com", "name": "ab", "password": "Zzzzzzzz1!"},
	} {
		raw, _ := json.Marshal(b)
		req := httptest.NewRequest(http.MethodPost, "/auth/register", strings.NewReader(string(raw)))
		req.RemoteAddr = "192.0.2.77:1000"
		rec := httptest.NewRecorder()
		e.srv.Register(rec, req)
		if rec.Code != http.StatusBadRequest {
			t.Errorf("%q: %d %s", b, rec.Code, rec.Body)
		}
	}
}

func TestPasskeyNameIsNeverCutInsideACharacter(t *testing.T) {
	for in, want := range map[string]string{
		"": "Passkey", "  ": "Passkey", " Phone ": "Phone",
		strings.Repeat("a", 70):            strings.Repeat("a", 60),
		"a" + strings.Repeat("\u00e9", 40): "a" + strings.Repeat("\u00e9", 29),
	} {
		if got := passkeyName(in); got != want {
			t.Errorf("passkeyName(%q) = %q, want %q", in, got, want)
		}
	}
}

// Disconnecting forgets the per-person keys too, so none is left for whatever
// address is saved next.
func TestDawarichDisconnectForgetsPersonKeys(t *testing.T) {
	e := newDawarichTestEnv(t, func(string) int { return 200 })
	e.route("DELETE", "/admin/dawarich", e.srv.AdminDeleteDawarich)
	e.route("PUT", "/admin/dawarich/users/{id}", e.srv.AdminPutDawarichUser)
	a := newDawarichListener(t, reply200)
	e.mustCode("A", "PUT", "/admin/dawarich", map[string]any{"base_url": a.url, "api_key": "MAIN"}, 200)
	if code, _, raw := e.do("A", "PUT", "/admin/dawarich/users/"+e.ids["B"], map[string]any{"api_key": "PERSON-B", "enabled": true}); code != 200 {
		t.Fatalf("map person: %d %s", code, raw)
	}
	e.mustCode("A", "DELETE", "/admin/dawarich", nil, 200)
	var n int
	if err := e.pool.QueryRow(context.Background(),
		`SELECT (SELECT count(*) FROM dawarich_settings) + (SELECT count(*) FROM dawarich_user_map)`).Scan(&n); err != nil || n != 0 {
		t.Fatalf("%d rows left, %v", n, err)
	}
}
