package middleware

import (
	"errors"
	"io"
	"net/http"
	"strings"
	"unicode/utf8"
)

// PostgreSQL text cannot hold U+0000 or bytes that are not UTF-8, so either one
// in an id, a filter or a name can only end as a database error. RejectNUL
// answers 400 up front instead: for the decoded path and query of every request,
// and for JSON bodies (where a NUL is spelled \u0000, and the decoder repairs
// broken UTF-8 itself) of every route that does not opt out below.

var errNULInBody = errors.New("NUL character in request body")

// nulBodyAllowed lists the routes whose bodies are passed on untouched:
//
//   - location reports, phone status and sealed items: a phone drops what is
//     answered 400, and one odd field must not cost a whole batch;
//   - alerts, where the handler strips the character so a call for help always
//     goes out;
//   - sign-in and password routes, where the value is hashed, never stored.
func nulBodyAllowed(p string) bool {
	switch p {
	case "/auth/register":
		return false
	case "/devices/heartbeat", "/trips/sensor-events", "/crash-alerts", "/push/ack", "/me/password",
		"/alerts/sos", "/alerts/help", "/alerts/check-in":
		return true
	}
	return strings.HasPrefix(p, "/auth/") || strings.HasPrefix(p, "/locations") ||
		strings.HasPrefix(p, "/internal/") || strings.HasSuffix(p, "/e2ee/batch") || strings.HasSuffix(p, "/e2ee/blobs")
}

// storable reports whether the database can hold s as text.
func storable(s string) bool { return utf8.ValidString(s) && strings.IndexByte(s, 0) < 0 }

// RejectNUL refuses requests that carry a NUL character or, in the path or
// query, broken UTF-8 (see above).
func RejectNUL(next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		bad := !storable(r.URL.Path)
		if !bad && (strings.Contains(r.URL.RawQuery, "%") || !utf8.ValidString(r.URL.RawQuery)) {
			for k, vs := range r.URL.Query() {
				bad = bad || !storable(k)
				for _, v := range vs {
					bad = bad || !storable(v)
				}
			}
		}
		if bad {
			w.Header().Set("Content-Type", "application/json")
			w.WriteHeader(http.StatusBadRequest)
			_, _ = io.WriteString(w, `{"error":"invalid character in request"}`)
			return
		}
		if r.Body != nil && r.Body != http.NoBody && !nulBodyAllowed(r.URL.Path) {
			r.Body = &nulGuard{ReadCloser: r.Body}
		}
		next.ServeHTTP(w, r)
	})
}

// nulGuard passes a body through and fails the read at a JSON \u0000 escape, so
// the handler's decoder reports a bad request. It never buffers, and leaves
// anything that does not start like a JSON object or array (an image) alone.
type nulGuard struct {
	io.ReadCloser
	started, off bool
	esc          int // characters of `\u0000` matched so far
	failed       bool
}

const nulEscape = `\u0000`

func (g *nulGuard) Read(p []byte) (int, error) {
	if g.failed {
		return 0, errNULInBody
	}
	n, err := g.ReadCloser.Read(p)
	for i := 0; i < n && !g.off; i++ {
		c := p[i]
		if !g.started {
			switch c {
			case ' ', '\t', '\r', '\n':
				continue
			case '{', '[':
				g.started = true
			default:
				g.off = true
			}
			continue
		}
		switch {
		case c == nulEscape[g.esc]:
			g.esc++
		case g.esc != 1 && c == '\\':
			g.esc = 1
		default:
			// Includes an escaped backslash: `\\u0000` is plain text.
			g.esc = 0
		}
		if g.esc == len(nulEscape) {
			g.failed = true
			return i, errNULInBody
		}
	}
	return n, err
}
