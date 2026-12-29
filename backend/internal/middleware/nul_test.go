package middleware

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/iotest"
)

func nulStatus(method, target string, body io.Reader) (int, map[string]any) {
	var got map[string]any
	h := RejectNUL(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if method != http.MethodGet {
			if err := json.NewDecoder(r.Body).Decode(&got); err != nil {
				w.WriteHeader(http.StatusBadRequest)
				return
			}
		}
		w.WriteHeader(http.StatusOK)
	}))
	rec := httptest.NewRecorder()
	h.ServeHTTP(rec, httptest.NewRequest(method, target, body))
	return rec.Code, got
}

func TestRejectNULInPathAndQuery(t *testing.T) {
	for target, want := range map[string]int{
		"/api/admin/sessions/a%00b":      400,
		"/api/admin/audit?q=a%00b":       400,
		"/api/admin/audit?a%00b=q":       400,
		"/api/admin/audit?q=a%2500b":     200, // the text "%00"
		"/api/admin/audit?q=ab":          200,
		"/geocode/search?q=h%C3%A9":      200,
		"/circles/a%FFb":                 400,
		"/api/admin/audit?q=a%FFb":       400,
		"/api/admin/audit?q=a\xffb":      400,
		"/api/admin/audit?q=a%ED%A0%80b": 400, // half of a surrogate pair
		"/geocode/search?q=%F0%9F%8F%A0": 200,
	} {
		if got, _ := nulStatus("GET", target, nil); got != want {
			t.Errorf("GET %s: %d, want %d", target, got, want)
		}
	}
}

func TestRejectNULInJSONBody(t *testing.T) {
	for body, want := range map[string]int{
		`{"name":"a\u0000b"}`:        400,
		`{"name":"\\\u0000"}`:        400, // escaped backslash, then a NUL
		`{"name":"\\\\\u0000"}`:      400,
		`  [{"name":"\u0000"}]`:      400,
		`{"name":"\\u0000"}`:         200, // the text \u0000
		`{"name":"\u000a\u00e9 \n"}`: 200,
		`{"name":"plain"}`:           200,
	} {
		if strings.HasPrefix(strings.TrimSpace(body), "[") {
			continue // decoded separately below: the helper wants an object
		}
		for name, rd := range map[string]io.Reader{
			"whole": strings.NewReader(body), "byte by byte": iotest.OneByteReader(strings.NewReader(body)),
		} {
			if got, _ := nulStatus("PATCH", "/me", rd); got != want {
				t.Errorf("%s (%s): %d, want %d", body, name, got, want)
			}
		}
	}
	g := &nulGuard{ReadCloser: io.NopCloser(strings.NewReader(`  [{"name":"\u0000"}]`))}
	if _, err := io.ReadAll(g); err == nil {
		t.Error("array body with a NUL was accepted")
	}
}

func TestRejectNULLeavesUploadsAlone(t *testing.T) {
	img := "\x89PNG\r\n\x1a\n{\\u0000}\x00\x00"
	b, err := io.ReadAll(&nulGuard{ReadCloser: io.NopCloser(strings.NewReader(img))})
	if err != nil || string(b) != img {
		t.Fatalf("upload changed: %q %v", b, err)
	}
}

// Reports from phones, calls for help and sign-in are never turned away for it.
func TestRejectNULNeverBlocksPhonesOrSignIn(t *testing.T) {
	for _, p := range []string{
		"/locations", "/locations/batch", "/locations/watch", "/devices/heartbeat", "/trips/sensor-events", "/crash-alerts",
		"/alerts/sos", "/alerts/help", "/alerts/check-in", "/push/ack", "/auth/login", "/auth/refresh", "/auth/password/reset",
		"/me/password", "/circles/c1/e2ee/batch", "/internal/e2ee/ingest",
	} {
		if got, m := nulStatus("POST", p, strings.NewReader(`{"note":"a\u0000b"}`)); got != 200 || m["note"] != "a\x00b" {
			t.Errorf("%s: %d %q", p, got, m["note"])
		}
	}
	if got, _ := nulStatus("POST", "/auth/register", strings.NewReader(`{"name":"a\u0000b"}`)); got != 400 {
		t.Errorf("/auth/register: %d, want 400", got)
	}
}
