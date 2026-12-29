package handlers

import (
	"net"
	"net/http"
	"time"
)

const (
	loginPerIP     = 20
	loginPerEmail  = 8
	loginWindow    = 15 * time.Minute
	registerPerIP  = 5
	registerWindow = time.Hour
	refreshPerIP   = 60
	refreshWindow  = 15 * time.Minute
	joinPerIP      = 10
	joinWindow     = 15 * time.Minute

	// Previously unthrottled endpoints (BSEC-006).
	passwordFailsPerUser = 5
	passwordFailsWindow  = 15 * time.Minute
	deleteMePerUser      = 3
	deleteMeWindow       = time.Hour
	deviceCreatePerUser  = 10
	deviceCreateWindow   = time.Hour
	heartbeatPerUser     = 120
	heartbeatWindow      = time.Minute
	sharePerIP           = 60
	shareWindow          = time.Minute
)

// allowAuth records a hit against AuthLimit. When the limiter is nil (tests),
// the request is allowed. A 429 is written when the window is exhausted.
func (s *Server) allowAuth(w http.ResponseWriter, key string, max int, window time.Duration) bool {
	if s.AuthLimit == nil {
		return true
	}
	if s.AuthLimit.Allow(key, max, window) {
		return true
	}
	writeError(w, http.StatusTooManyRequests, "too many requests")
	return false
}

// allowKey is allowAuth for per-user keys.
func (s *Server) allowKey(w http.ResponseWriter, key string, max int, window time.Duration) bool {
	return s.allowAuth(w, key, max, window)
}

// limiterIP normalizes an address for use in a limiter key. IPv6 clients
// usually hold a whole /64, so they are keyed by it; otherwise one host could
// mint unlimited "different" addresses.
func limiterIP(ip string) string {
	parsed := net.ParseIP(ip)
	if parsed == nil {
		return ip
	}
	if v4 := parsed.To4(); v4 != nil {
		return v4.String()
	}
	return parsed.Mask(net.CIDRMask(64, 128)).String() + "/64"
}

func authIPKey(kind, ip string) string {
	return kind + ":ip:" + limiterIP(ip)
}

// authEmailKey scopes login failures to (email, ip): an attacker can only lock
// themselves out of an account, never the account's owner connecting from
// another address.
func authEmailKey(email, ip string) string {
	return "login:email:" + email + "|" + limiterIP(ip)
}

// guess is one attempt at a secret, counted before the secret is checked (see
// sms.Limiter.Reserve). It stays counted only when wrong is called.
type guess struct {
	undo    func()
	counted bool
}

// wrong keeps the attempt counted: a wrong secret was presented.
func (g *guess) wrong() { g.counted = true }

// done takes the attempt back unless it was wrong. Defer it.
func (g *guess) done() {
	if !g.counted {
		g.undo()
	}
}

// beginGuess counts one attempt against key, answering 429 when max wrong ones
// (or checks still running) are already counted in window. A nil limiter (tests)
// allows everything.
func (s *Server) beginGuess(w http.ResponseWriter, key string, max int, window time.Duration) (*guess, bool) {
	if s.AuthLimit == nil {
		return &guess{undo: func() {}}, true
	}
	undo, ok := s.AuthLimit.Reserve(key, max, window)
	if !ok {
		writeError(w, http.StatusTooManyRequests, "too many requests")
		return nil, false
	}
	return &guess{undo: undo}, true
}

// beginLogin is beginGuess for the failed-login budget of an (email, ip) pair.
// Wrong password, wrong code and unknown email all count alike, so the limiter does
// not reveal which emails exist.
func (s *Server) beginLogin(w http.ResponseWriter, key string) (*guess, bool) {
	return s.beginGuess(w, key, loginPerEmail, loginWindow)
}

func (s *Server) loginSucceeded(key string) {
	if s.AuthLimit != nil {
		s.AuthLimit.Reset(key)
	}
}
