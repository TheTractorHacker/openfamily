package handlers

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/jackc/pgx/v5/pgconn"
	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/TheTractorHacker/openfamily/backend/internal/models"
)

type registerRequest struct {
	Email      string `json:"email"`
	Password   string `json:"password"`
	Name       string `json:"name"`
	InviteCode string `json:"invite_code,omitempty"`
}

type loginRequest struct {
	Email    string `json:"email"`
	Password string `json:"password"`
	TOTPCode string `json:"totp_code,omitempty"`
	// SignIn says where the password came from: "typed" by a person, or
	// "silent" when the app used the one it had saved. Apps up to 0.26.50 send
	// nothing.
	SignIn string `json:"sign_in,omitempty"`
}

type tokenPair struct {
	AccessToken  string `json:"access_token"`
	RefreshToken string `json:"refresh_token"`
	TokenType    string `json:"token_type"`
	ExpiresIn    int64  `json:"expires_in"`
}

// Register creates a new user account. When the server requires an invite
// (RequireInvite), the request must carry a valid invite code, which assigns
// the new user to the code's family and role. When invites are not required,
// a code is still honored if present (so joining a family works in open mode),
// and a missing code creates an unassigned account as before.
func (s *Server) Register(w http.ResponseWriter, r *http.Request) {
	if !s.allowAuth(w, authIPKey("register", clientIP(r)), registerPerIP, registerWindow) {
		return
	}
	var req registerRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	req.InviteCode = strings.TrimSpace(req.InviteCode)
	if req.Email == "" || req.Password == "" || req.Name == "" {
		writeError(w, http.StatusBadRequest, "email, password, and name are required")
		return
	}
	// The sign-up form (join_page.go) calls this without the router's own check.
	if strings.ContainsRune(req.Email, 0) || strings.ContainsRune(req.Name, 0) {
		writeError(w, http.StatusBadRequest, "invalid character in email or name")
		return
	}
	if len(req.Password) < 8 {
		writeError(w, http.StatusBadRequest, "password must be at least 8 characters")
		return
	}
	if len(req.Password) > auth.MaxPasswordLength {
		writeError(w, http.StatusBadRequest, "password must be at most 256 bytes")
		return
	}

	hash, err := auth.HashPassword(req.Password)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to hash password")
		return
	}

	// Guard before any DB resources are held (a storm delay may sleep here).
	if req.InviteCode != "" && s.inviteLocked(w, r, normalizeCode(req.InviteCode), "") {
		return
	}

	tx, err := s.Pool.Begin(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to begin transaction")
		return
	}
	defer tx.Rollback(r.Context())

	if req.InviteCode != "" {
		if err := lockInviteRights(r.Context(), tx, normalizeCode(req.InviteCode)); err != nil {
			writeError(w, http.StatusInternalServerError, "failed to validate invite code")
			return
		}
	}
	// Resolve the family and role for the new user.
	var familyID *string
	var joinCircleID string // a code for an app-made circle: the new account joins it below
	joinCircleRole := models.RoleMember
	role := models.RoleMember
	if req.InviteCode != "" {
		fid, cid, rl, err := s.redeemInviteCode(r.Context(), tx, req.InviteCode, true)
		if err != nil {
			var ie *inviteError
			if errors.As(err, &ie) {
				s.inviteFailed(normalizeCode(req.InviteCode), "")
				writeError(w, http.StatusBadRequest, ie.msg)
			} else {
				writeError(w, http.StatusInternalServerError, "failed to validate invite code")
			}
			return
		}
		familyID = fid
		role = rl
		if fid == nil {
			// users.role is the legacy family role: an app-made circle's invite role applies to the circle only.
			joinCircleID, joinCircleRole = cid, rl
			role = models.RoleMember
		}
	} else if s.RequireInvite {
		writeError(w, http.StatusForbidden, "an invite code is required to register")
		return
	}

	var user models.User
	// A child account that starts its life in a family is managed by that family
	// (see familyResetRight).
	err = tx.QueryRow(r.Context(), `
		INSERT INTO users (email, name, password_hash, family_id, role, managed_by_family_id)
		VALUES ($1, $2, $3, $4::uuid, $5::text, CASE WHEN $5::text = 'child' THEN $4::uuid END)
		RETURNING id, family_id, email, name, role, totp_enabled, created_at, updated_at`,
		req.Email, req.Name, hash, familyID, role,
	).Scan(&user.ID, &user.FamilyID, &user.Email, &user.Name, &user.Role, &user.TOTPEnabled, &user.CreatedAt, &user.UpdatedAt)
	if err != nil {
		if isUniqueViolation(err) {
			// BSEC-012: answer exactly as for a new account, so the response
			// does not reveal that the email exists. Nothing was created (the
			// transaction rolls back, so an invite is not consumed either);
			// the person can sign in or ask an admin for a reset code.
			s.logAudit(r.Context(), "", "", "auth.register_duplicate", "registration for an existing email", clientIP(r))
			writeJSON(w, http.StatusCreated, decoyRegistration(req.Email, req.Name, familyID, role))
			return
		}
		writeError(w, http.StatusInternalServerError, "failed to create user")
		return
	}

	if joinCircleID != "" {
		cr := "member"
		if joinCircleRole == models.RoleAdmin {
			cr = "admin"
		}
		if _, err := tx.Exec(r.Context(), `
			INSERT INTO circle_members (circle_id, user_id, role) VALUES ($1, $2, $3)
			ON CONFLICT (circle_id, user_id) DO NOTHING`, joinCircleID, user.ID, cr); err != nil {
			writeError(w, http.StatusInternalServerError, "failed to join circle")
			return
		}
	}

	if err := tx.Commit(r.Context()); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to commit")
		return
	}
	if joinCircleID != "" && s.hub != nil {
		s.hub.subscribeUser(user.ID, joinCircleID)
	}

	s.logAudit(r.Context(), user.ID, "", "auth.register", "registered "+user.Email, clientIP(r))
	writeJSON(w, http.StatusCreated, user)
}

// Login verifies credentials (and TOTP when enabled) and returns a token pair.
func (s *Server) Login(w http.ResponseWriter, r *http.Request) {
	if !s.allowAuth(w, authIPKey("login", clientIP(r)), loginPerIP, loginWindow) {
		return
	}
	var req loginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	emailKey := authEmailKey(req.Email, clientIP(r))
	attempt, ok := s.beginLogin(w, emailKey)
	if !ok {
		return
	}
	defer attempt.done()

	if len(req.Password) > auth.MaxPasswordLength || strings.ContainsRune(req.Email, 0) {
		// Never feed oversized input to Argon2; no account has a NUL in its email.
		writeError(w, http.StatusUnauthorized, "invalid credentials")
		return
	}

	var user models.User
	err := s.Pool.QueryRow(r.Context(), `
		SELECT id, family_id, email, name, role, password_hash, COALESCE(totp_secret, ''), totp_enabled, token_version, created_at, updated_at
		FROM users WHERE email = $1`, req.Email,
	).Scan(&user.ID, &user.FamilyID, &user.Email, &user.Name, &user.Role,
		&user.PasswordHash, &user.TOTPSecret, &user.TOTPEnabled, &user.TokenVersion, &user.CreatedAt, &user.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		// Avoid leaking which emails exist: same HTTP body and audit text,
		// and the same Argon2 cost as a real account (BSEC-012).
		burnPasswordCheck(req.Password)
		attempt.wrong()
		s.logAudit(r.Context(), "", "", "auth.login_failed", "login failed", clientIP(r))
		writeError(w, http.StatusUnauthorized, "invalid credentials")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load user")
		return
	}

	ok, err = auth.VerifyPassword(req.Password, user.PasswordHash)
	if err != nil || !ok {
		attempt.wrong()
		s.logAudit(r.Context(), user.ID, "", "auth.login_failed", "login failed", clientIP(r))
		writeError(w, http.StatusUnauthorized, "invalid credentials")
		return
	}

	if user.TOTPEnabled {
		// A 6-digit TOTP code (each time step usable once) or a recovery code.
		good, answered := s.loginSecondFactor(w, r, user.ID, user.TOTPSecret, req.TOTPCode)
		if answered {
			return
		}
		if !good {
			attempt.wrong()
			s.logAudit(r.Context(), user.ID, "", "auth.login_failed", "login failed", clientIP(r))
			writeError(w, http.StatusUnauthorized, "invalid totp code")
			return
		}
	}

	mode := req.SignIn
	if user.TOTPEnabled {
		// A second factor cannot come from a saved password, so somebody is there.
		mode = signInTyped
	}
	jti, refused, err := s.openSession(r, user, mode)
	if err != nil {
		writeError(w, http.StatusServiceUnavailable, "temporarily unavailable")
		return
	}
	if refused {
		s.logAudit(r.Context(), user.ID, "", "auth.login_refused",
			"automatic sign-in refused: this phone was signed out and needs the password typed", clientIP(r))
		msg := signedOutMessage
		if mode == "" {
			msg = signedOutUpdateMessage
		}
		writeJSON(w, http.StatusUnauthorized, map[string]string{"error": msg, "code": codeSignedOut})
		return
	}

	familyID := ""
	if user.FamilyID != nil {
		familyID = *user.FamilyID
	}
	s.loginSucceeded(emailKey)
	s.logAudit(r.Context(), user.ID, familyID, "auth.login", "login for "+user.Email, clientIP(r))
	// Opportunistic cleanup of long-expired rows; never blocks login.
	go func() { _ = s.refreshSessions().Purge(context.Background()) }()
	amr := ""
	if user.TOTPEnabled { // the challenge above was passed
		amr = auth.AMRTOTP
	}
	s.issueTokens(w, user, jti, amr)
}

// Refresh rotates a refresh token into a new token pair.
func (s *Server) Refresh(w http.ResponseWriter, r *http.Request) {
	if !s.allowAuth(w, authIPKey("refresh", clientIP(r)), refreshPerIP, refreshWindow) {
		return
	}
	var req struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	claims, err := s.TM.Parse(req.RefreshToken, auth.RefreshToken)
	if err != nil {
		s.logAudit(r.Context(), "", "", "auth.refresh_failed", "invalid refresh token", clientIP(r))
		if old, err := s.TM.ParseExpired(req.RefreshToken, auth.RefreshToken); err == nil {
			s.refuseRefresh(w, r, old.UserID, old.ID) // genuine, only too old
			return
		}
		writeError(w, http.StatusUnauthorized, "invalid refresh token")
		return
	}

	var user models.User
	err = s.Pool.QueryRow(r.Context(), `
		SELECT id, family_id, email, name, role, totp_enabled, token_version, created_at, updated_at
		FROM users WHERE id = $1`, claims.UserID,
	).Scan(&user.ID, &user.FamilyID, &user.Email, &user.Name, &user.Role,
		&user.TOTPEnabled, &user.TokenVersion, &user.CreatedAt, &user.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusUnauthorized, "user no longer exists")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load user")
		return
	}
	if claims.TokenVersion != user.TokenVersion {
		s.refuseRefresh(w, r, user.ID, claims.ID)
		return
	}

	newJTI, status := s.rotateRefreshToken(r.Context(), user.ID, claims.ID)
	switch status {
	case refreshRotated:
		if key := installIDHeader(r); key != "" && s.Pool != nil {
			// Sign-ins older than the install header, or made without it.
			_, _ = s.Pool.Exec(r.Context(), `UPDATE refresh_sessions SET client_key = $2 WHERE jti = $1 AND client_key IS NULL`, newJTI, key)
		}
	case refreshRetried:
		s.logAudit(r.Context(), user.ID, "", "auth.refresh_retry",
			fmt.Sprintf("refresh token answered again with the same successor (jti %s, ua %q)", shortJTI(claims.ID), truncateUA(r.UserAgent())), clientIP(r))
	case refreshReuse:
		// Say which client replayed which token, so a repeated logout can be
		// traced: the token's age, its jti prefix and the caller's user agent.
		age := "unknown"
		if claims.IssuedAt != nil {
			age = time.Since(claims.IssuedAt.Time).Round(time.Second).String()
		}
		jti := claims.ID
		if len(jti) > 8 {
			jti = jti[:8]
		}
		if s.Pool != nil && claims.ID != "" {
			var sid string
			if s.Pool.QueryRow(r.Context(), `SELECT family_id FROM refresh_sessions WHERE jti = $1 AND user_id = $2`, claims.ID, user.ID).Scan(&sid) == nil {
				s.dropSessionSockets(user.ID, sid)
			}
		}
		s.logAudit(r.Context(), user.ID, "", "auth.refresh_reuse",
			fmt.Sprintf("refresh token reuse detected; session family revoked (token age %s, jti %s, ua %q)",
				age, jti, truncateUA(r.UserAgent())), clientIP(r))
		s.refuseRefresh(w, r, user.ID, claims.ID)
		return
	case refreshRevoked:
		s.logAudit(r.Context(), user.ID, "", "auth.refresh_revoked",
			fmt.Sprintf("refresh token of an already ended session refused (jti %s, ua %q)", shortJTI(claims.ID), truncateUA(r.UserAgent())), clientIP(r))
		s.refuseRefresh(w, r, user.ID, claims.ID)
		return
	case refreshRejected:
		s.refuseRefresh(w, r, user.ID, claims.ID)
		return
	default:
		writeError(w, http.StatusInternalServerError, "failed to rotate refresh token")
		return
	}
	s.issueTokens(w, user, newJTI, claims.AMR)
}

// Logout ends the caller's own sign-in: its access and refresh tokens and the
// reporting key of this phone. Other devices stay signed in and keep reporting;
// LogoutAll ends those too. The client still clears local storage.
func (s *Server) Logout(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	var err error
	if claims.SessionID != "" {
		_, err = s.signOutOwnSession(r, claims.UserID, claims.SessionID)
	} else {
		// A token that does not say which sign-in it belongs to (none are issued
		// to apps any more): ending everything is the only safe answer.
		err = s.endAllSessions(r, claims.UserID)
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to log out")
		return
	}
	s.logAudit(r.Context(), claims.UserID, "", "auth.logout", "logged out", clientIP(r))
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

// issueTokens writes a fresh token pair. refreshJTI is the id of the (already
// stored) refresh token to embed.
type refreshStatus int

const (
	refreshRotated refreshStatus = iota
	// refreshRetried: the token had already been renewed and its successor is handed out again (the phone never
	// got the first answer). Treated as success; audited so a replay by someone else would be visible.
	refreshRetried
	refreshRejected
	refreshReuse
	// refreshRevoked: a never-used token of a session that was already over.
	refreshRevoked
	refreshError
)

// rotateRefreshToken spends oldJTI and returns the id of its successor. Every
// refresh token is single-use; presenting a spent one revokes its whole
// family. An empty oldJTI is a token issued before rotation existed: it is
// accepted once and replaced by a tracked token (replay of such legacy tokens
// cannot be detected).
func (s *Server) rotateRefreshToken(ctx context.Context, userID, oldJTI string) (string, refreshStatus) {
	newJTI, err := newTokenID()
	if err != nil {
		return "", refreshError
	}
	expires := time.Now().Add(s.TM.RefreshTTL())
	if oldJTI == "" {
		if err := s.refreshSessions().Create(ctx, userID, newJTI, expires); err != nil {
			return "", refreshError
		}
		return newJTI, refreshRotated
	}
	out, issued, err := s.refreshSessions().Rotate(ctx, userID, oldJTI, newJTI, expires)
	if err != nil {
		return "", refreshError
	}
	switch out {
	case rotateOK:
		if issued != newJTI {
			return issued, refreshRetried // an earlier answer was lost: the same successor again
		}
		return issued, refreshRotated
	case rotateReused:
		return "", refreshReuse
	case rotateRevoked:
		return "", refreshRevoked
	}
	return "", refreshRejected
}

func (s *Server) issueTokens(w http.ResponseWriter, user models.User, refreshJTI, amr string) {
	pair, ok := s.mintTokens(w, user, refreshJTI, amr)
	if !ok {
		return
	}
	writeJSON(w, http.StatusOK, pair)
}

// mintTokens builds a token pair for a session with authentication method
// amr, writing the error response itself when it fails.
func (s *Server) mintTokens(w http.ResponseWriter, user models.User, refreshJTI, amr string) (tokenPair, bool) {
	familyID := ""
	if user.FamilyID != nil {
		familyID = *user.FamilyID
	}
	sid := ""
	if s.Pool != nil {
		// Never a token without its sign-in: signing that out would not stop it.
		// Asking again is safe, also for a refresh (see refreshIdempotentWindow).
		if err := s.Pool.QueryRow(context.Background(), `
			SELECT family_id FROM refresh_sessions WHERE jti = $1`, refreshJTI).Scan(&sid); err != nil || sid == "" {
			writeError(w, http.StatusServiceUnavailable, "temporarily unavailable")
			return tokenPair{}, false
		}
	}
	access, err := s.TM.IssueAccessSession(user.ID, familyID, user.TokenVersion, amr, sid)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue access token")
		return tokenPair{}, false
	}
	refresh, err := s.TM.IssueRefreshWithIDAMR(user.ID, familyID, user.TokenVersion, refreshJTI, amr)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue refresh token")
		return tokenPair{}, false
	}
	return tokenPair{
		AccessToken:  access,
		RefreshToken: refresh,
		TokenType:    "Bearer",
		ExpiresIn:    int64(s.TM.AccessTTL() / time.Second),
	}, true
}

func isUniqueViolation(err error) bool {
	var pgErr *pgconn.PgError
	return errors.As(err, &pgErr) && pgErr.Code == "23505"
}

// decoyRegistration is the 201 body for a registration whose email already
// exists. It has the shape of a real new user but a random id.
func decoyRegistration(email, name string, familyID *string, role models.Role) models.User {
	b := make([]byte, 16)
	_, _ = rand.Read(b)
	b[6] = b[6]&0x0f | 0x40 // UUID v4 layout
	b[8] = b[8]&0x3f | 0x80
	id := fmt.Sprintf("%x-%x-%x-%x-%x", b[0:4], b[4:6], b[6:8], b[8:10], b[10:])
	// The database keeps microseconds: more digits would tell the two apart.
	now := time.Now().Truncate(time.Microsecond)
	return models.User{ID: id, FamilyID: familyID, Email: email, Name: name, Role: role, CreatedAt: now, UpdatedAt: now}
}

// truncateUA bounds a client-supplied user agent before it is logged.
func truncateUA(ua string) string {
	if len(ua) > 80 {
		return ua[:80]
	}
	return ua
}

func shortJTI(j string) string {
	if len(j) > 8 {
		return j[:8]
	}
	return j
}
