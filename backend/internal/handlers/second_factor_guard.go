package handlers

import (
	"context"
	"net/http"
	"sync"
	"time"
)

// Account-wide brake on wrong authenticator codes at sign-in. The other limits
// count per address, which does not help an account whose password is known to
// somebody with many addresses. After secondFactorFree wrong codes within
// secondFactorWindow, codes for that account are checked one at a time with a
// pause, wherever they come from, and the owner is told.
//
// It must never keep the owner out: nothing is locked, a phone that was signed in
// before has a queue of its own (its install id is known to nobody else), and
// recovery codes, which are far too long to guess, are not slowed at all. Only
// somebody who already gave the right password gets here.
const (
	secondFactorFree        = 5
	secondFactorWindow      = time.Hour
	secondFactorQueue       = 3 // waiting per queue; bounds memory and the wait
	secondFactorNotifyEvery = 6 * time.Hour
)

// secondFactorDelay times secondFactorQueue stays below the 15 seconds after which
// the app gives up: a code used by an abandoned request would be spent.
var secondFactorDelay = 4 * time.Second

type slowLane struct {
	turn  chan struct{}
	users int
}

var (
	slowLanesMu sync.Mutex
	slowLanes   = map[string]*slowLane{}
)

// waitSlowLane waits for its turn in the queue named key and then for
// secondFactorDelay. False: the queue is full or the client has gone.
func waitSlowLane(ctx context.Context, key string) bool {
	slowLanesMu.Lock()
	l := slowLanes[key]
	if l == nil {
		l = &slowLane{turn: make(chan struct{}, 1)}
		slowLanes[key] = l
	}
	if l.users >= secondFactorQueue {
		slowLanesMu.Unlock()
		return false
	}
	l.users++
	slowLanesMu.Unlock()
	defer func() {
		slowLanesMu.Lock()
		if l.users--; l.users == 0 {
			delete(slowLanes, key)
		}
		slowLanesMu.Unlock()
	}()
	select {
	case l.turn <- struct{}{}:
	case <-ctx.Done():
		return false
	}
	defer func() { <-l.turn }()
	select {
	case <-time.After(secondFactorDelay):
		return true
	case <-ctx.Done():
		return false
	}
}

// loginSecondFactor checks the second factor of a sign-in whose password was
// right. ok says whether the code is good. When answered is true the response has
// been written (too many codes at once) and nothing was checked.
func (s *Server) loginSecondFactor(w http.ResponseWriter, r *http.Request, userID, storedSecret, code string) (ok, answered bool) {
	if code == "" {
		return false, false // the app asks for the code after this answer: not a guess
	}
	if s.AuthLimit == nil || !looksLikeTOTP(code) {
		return s.verifySecondFactor(r.Context(), userID, storedSecret, code), false
	}
	key := "login:2fa:" + userID
	if install := installIDHeader(r); install != "" {
		var known bool
		if err := s.Pool.QueryRow(r.Context(),
			`SELECT EXISTS (SELECT 1 FROM refresh_sessions WHERE user_id = $1 AND client_key = $2)`, userID, install).Scan(&known); err == nil && known {
			key += "|" + install
		}
	}
	undo, free := s.AuthLimit.Reserve(key, secondFactorFree, secondFactorWindow)
	if !free && !waitSlowLane(r.Context(), key) {
		w.Header().Set("Retry-After", "10")
		writeError(w, http.StatusTooManyRequests, "too many attempts, try again later")
		return false, true
	}
	if s.verifySecondFactor(r.Context(), userID, storedSecret, code) {
		undo()
		return true, false
	}
	if !free {
		s.AuthLimit.Record(key, secondFactorWindow)
	}
	if s.AuthLimit.Exceeded(key, secondFactorFree, secondFactorWindow) &&
		s.AuthLimit.Allow("login:2fa:told:"+userID, 1, secondFactorNotifyEvery) {
		s.logAudit(r.Context(), userID, "", "auth.second_factor_guessing",
			"several wrong two-factor codes after the right password; further codes are slowed down", clientIP(r))
		s.notifyAccount(r.Context(), userID, "Wrong two-factor codes",
			"Someone entered your password and then several wrong two-factor codes. If this was not you, change your password.")
	}
	return false, false
}

// notifyAccount tells somebody on all their devices about a security event of
// their own account. The devices are looked up now, so that phones the caller is
// about to cut off are still told; sending does not hold up the caller. Best
// effort, like every push.
func (s *Server) notifyAccount(ctx context.Context, userID, title, body string) {
	if s.Push == nil || s.Pool == nil {
		return
	}
	devs := s.pushDevices(ctx, []string{userID})
	if len(devs) == 0 {
		return
	}
	postCommitRunner.Submit(func() {
		ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
		defer cancel()
		s.pushToDevices(ctx, devs, fixedRender(title, body))
	})
}
