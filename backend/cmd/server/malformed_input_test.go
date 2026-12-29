package main

import (
	"context"
	"encoding/json"
	"net/http"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	mid "github.com/TheTractorHacker/openfamily/backend/internal/middleware"
)

// A request the server cannot make sense of is the caller's error: a malformed
// id or a NUL character is a 4xx on every route, never a 500. Like the authz
// matrix this walks main.go's own route table, so new routes are covered.

// externalOK are routes that are left out because they talk to an outside
// service or start a job, whatever the input.
func externalOK(rt parsedRoute) bool {
	return strings.HasPrefix(rt.path, "/geocode/") || strings.HasPrefix(rt.path, "/api/admin/version") ||
		strings.HasPrefix(rt.path, "/api/admin/builds") || strings.HasPrefix(rt.path, "/api/admin/apk") ||
		strings.HasPrefix(rt.path, "/api/admin/backups/")
}

type malformedCase struct {
	rt     parsedRoute
	path   string
	body   []byte
	reason string
}

func newMalformedFixture(t *testing.T) (*authzFixture, []parsedRoute) {
	t.Helper()
	all := parseMainRoutes(t)
	f := newAuthzFixture(t, all)
	if _, err := f.pool.Exec(context.Background(), `UPDATE users SET platform_admin = true WHERE id = $1`, f.aAdmin.id); err != nil {
		t.Fatal(err)
	}
	var routes []parsedRoute
	for _, rt := range all {
		if rt.authed() && rt.handler != "" && !externalOK(rt) {
			routes = append(routes, rt)
		}
	}
	f.rt = mid.RejectNUL(f.rt)
	return f, routes
}

func (f *authzFixture) expectNo500(t *testing.T, cases []malformedCase) {
	t.Helper()
	for _, c := range cases {
		code, body, pn := f.do(c.rt.method, c.path, f.aAdmin.token, c.body)
		if pn != nil {
			t.Errorf("%s (%s): panic: %v", c.rt.key(), c.reason, pn)
		} else if code == http.StatusInternalServerError {
			t.Errorf("%s (%s): %d %s", c.rt.key(), c.reason, code, trunc(body))
		}
	}
	if len(cases) < 20 {
		t.Fatalf("only %d cases; the route table changed shape?", len(cases))
	}
}

func fillParams(path string, value func(name string) string) string {
	for {
		i := strings.Index(path, "{")
		if i < 0 {
			return path
		}
		j := i + strings.Index(path[i:], "}")
		path = path[:i] + value(path[i+1:j]) + path[j+1:]
	}
}

func TestMalformedPathIDsAreClientErrors(t *testing.T) {
	f, routes := newMalformedFixture(t)
	var cases []malformedCase
	for _, rt := range routes {
		if !strings.Contains(rt.path, "{") {
			continue
		}
		for _, bad := range []string{"x", "a%00b", "a%ffb", "00000000-0000-4000-8000-00000000000g"} {
			p := fillParams(rt.path, func(string) string { return bad })
			q := ""
			if strings.Contains(rt.path, "history") {
				now := time.Now().UTC()
				q = "?format=csv&from=" + now.Add(-time.Hour).Format(time.RFC3339) + "&to=" + now.Format(time.RFC3339)
			}
			cases = append(cases, malformedCase{rt, p + q, f.body(), "id " + bad})
		}
		// Only the last id malformed: the ones before it pass their checks.
		if n := strings.Count(rt.path, "{"); n > 1 {
			i := 0
			p := fillParams(rt.path, func(string) string {
				if i++; i < n {
					return f.famA
				}
				return "x"
			})
			cases = append(cases, malformedCase{rt, p, f.body(), "last id x"})
		}
	}
	f.expectNo500(t, cases)
}

func TestMalformedQueryValuesAreClientErrors(t *testing.T) {
	f, routes := newMalformedFixture(t)
	params := []string{"user_id", "circle_id", "device_id", "family_id", "before", "after", "since", "q", "action", "type", "limit", "scope", "key_line"}
	var cases []malformedCase
	for _, rt := range routes {
		if rt.method != http.MethodGet || strings.Contains(rt.path, "/stream") {
			continue
		}
		base := fillParams(rt.path, func(name string) string {
			if name == "id" && strings.HasPrefix(rt.path, "/circles/") {
				return f.famA
			}
			return f.victimID(t, rt, name)
		})
		for _, p := range params {
			for _, bad := range []string{"x", "a\x00b", "a\xffb"} {
				cases = append(cases, malformedCase{rt, base + "?" + p + "=" + url.QueryEscape(bad), nil, p + "=" + url.QueryEscape(bad)})
			}
		}
	}
	f.expectNo500(t, cases)
}

// Every text and id field, one at a time, as a NUL-bearing string and (for ids)
// as a malformed one.
func TestMalformedBodyFieldsAreClientErrors(t *testing.T) {
	f, routes := newMalformedFixture(t)
	r := strings.NewReplacer("%FAM%", f.famA, "%PLACE%", f.ids["place"], "%USER%", f.aMember.id, "%DEV%", f.ids["device"])
	var cases []malformedCase
	for _, rt := range routes {
		if rt.method == http.MethodGet || selfDestructive[rt.key()] {
			continue
		}
		path := fillParams(rt.path, func(name string) string {
			if name == "id" && (strings.HasPrefix(rt.path, "/circles/") || strings.Contains(rt.path, "/families/")) {
				return f.famA
			}
			if name == "user_id" || strings.Contains(rt.path, "/members/") || strings.Contains(rt.path, "/users/") {
				return f.aMember.id
			}
			return "00000000-0000-4000-8000-000000000000"
		})
		if rt.method == http.MethodDelete || strings.HasSuffix(rt.path, "/role") {
			continue // no text input; would tear down the fixture
		}
		var fields map[string]any
		if err := json.Unmarshal([]byte(r.Replace(genericBody)), &fields); err != nil {
			t.Fatal(err)
		}
		for k, v := range fields {
			var bads []any
			switch v.(type) {
			case string:
				bads = append(bads, "a\x00b")
				if strings.HasSuffix(k, "_id") {
					bads = append(bads, "x")
				}
			case []any:
				bads = append(bads, []string{"x"}, []string{"a\x00b"})
			}
			for _, bad := range bads {
				fields[k] = bad
				b, _ := json.Marshal(fields)
				cases = append(cases, malformedCase{rt, path, b, k + " malformed"})
			}
			fields[k] = v
		}
	}
	f.expectNo500(t, cases)
}

// The routes without a sign-in answer malformed input the same way.
func TestMalformedPublicInputIsAClientError(t *testing.T) {
	all := parseMainRoutes(t)
	f, _ := newMalformedFixture(t)
	n := 0
	for _, rt := range all {
		if rt.authed() || rt.handler == "" || externalOK(rt) || strings.HasPrefix(rt.path, "/app.") || strings.HasSuffix(rt.path, "/ws") || strings.HasPrefix(rt.path, "/ws/") {
			continue
		}
		for _, bad := range []string{"x", "a%00b", "a%ffb"} {
			target := fillParams(rt.path, func(string) string { return bad })
			for _, q := range []string{"", "?code=" + bad, "?challenge_id=" + bad, "?after=" + bad + "&cursor=" + bad} {
				for _, body := range []string{`{}`, `{"email":"a\u0000b@example.com","password":"Zzzzzzzz1!","name":"a\u0000b","code":"a\u0000b","refresh_token":"a\u0000b","new_password":"Zzzzzzzz1!","invite_code":"a\u0000b"}`} {
					n++
					code, resp, pn := f.do(rt.method, target+q, "", []byte(body))
					if pn != nil || code == http.StatusInternalServerError {
						t.Errorf("%s %s%s %s: %d %s %v", rt.method, target, q, body, code, trunc(resp), pn)
					}
				}
			}
		}
	}
	if n < 100 {
		t.Fatalf("only %d cases; the route table changed shape?", n)
	}
}

func TestServerRejectsNULOnEveryRoute(t *testing.T) {
	src, err := os.ReadFile("main.go")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(src), "\n\tr.Use(mid.RejectNUL)\n") {
		t.Error("main.go must install mid.RejectNUL on the root router")
	}
}

// A call for help is stored and sent whatever its note contains.
func TestAlertsWithNULGoOutThroughTheWholeChain(t *testing.T) {
	f, _ := newMalformedFixture(t)
	for _, p := range []string{"/alerts/sos", "/alerts/help", "/alerts/check-in"} {
		code, body, pn := f.do(http.MethodPost, p, f.aMember.token, []byte(`{"note":"he\u0000lp","lat":1.5,"lon":2.5}`))
		if pn != nil || code != http.StatusCreated || !strings.Contains(body, `"note":"help"`) {
			t.Errorf("%s: %d %s %v", p, code, trunc(body), pn)
		}
	}
}
