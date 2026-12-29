package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"strings"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/TheTractorHacker/openfamily/backend/internal/models"
	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"
)

const (
	resetCodeTTL      = 30 * time.Minute
	resetCodeLen      = 12
	resetIssuePerUser = 10
	resetIssueWindow  = time.Hour
	resetRedeemPerIP  = 10
	resetRedeemWindow = 15 * time.Minute
	resetFailsPerKey  = 5
)

var errBadResetCode = errors.New("invalid or expired reset code")

// ChangePassword is the step-up password change: current password (and TOTP
// when enabled) required, the hash update and token_version bump are one
// statement, every other session and device key is revoked, and the caller
// gets a fresh token pair so this device stays signed in.
func (s *Server) ChangePassword(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	var req struct {
		CurrentPassword string `json:"current_password"`
		NewPassword     string `json:"new_password"`
		TOTPCode        string `json:"totp_code"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	if err := validatePasswordChange(req.CurrentPassword, req.NewPassword); err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}
	user, ok := s.changeOwnPassword(w, r, claims.UserID, req.CurrentPassword, req.NewPassword, req.TOTPCode)
	if !ok {
		return
	}

	jti, err := newTokenID()
	if err == nil {
		err = s.refreshSessions().Create(r.Context(), user.ID, jti, time.Now().Add(s.TM.RefreshTTL()))
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue refresh token")
		return
	}
	_ = tagSession(r, s.Pool, jti)
	s.issueTokens(w, user, jti, claims.AMR)
}

// changeOwnPassword is what every route on which somebody changes their own
// password does: step-up, the new hash, and the end of every session, device key
// and public share link. Unused reset codes go with the old password (trigger of
// migration 000433). Passkeys stay: they are the owner's to remove. It writes the
// error response itself and returns false on failure.
func (s *Server) changeOwnPassword(w http.ResponseWriter, r *http.Request, userID, current, next, totpCode string) (user models.User, ok bool) {
	if !s.stepUp(w, r, userID, current, totpCode) {
		return user, false
	}
	newHash, err := auth.HashPassword(next)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to hash password")
		return user, false
	}
	err = s.Pool.QueryRow(r.Context(), `
		UPDATE users SET password_hash = $1, token_version = token_version + 1, updated_at = now()
		WHERE id = $2
		RETURNING id, family_id, email, name, role, totp_enabled, token_version, created_at, updated_at`,
		newHash, userID,
	).Scan(&user.ID, &user.FamilyID, &user.Email, &user.Name, &user.Role,
		&user.TOTPEnabled, &user.TokenVersion, &user.CreatedAt, &user.UpdatedAt)
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusNotFound, "profile not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update password")
		return
	}
	if err := s.revokeAllSessions(r.Context(), user.ID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to invalidate sessions")
		return
	}
	if err := s.cutOffPhones(r.Context(), user.ID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to revoke device keys")
		return
	}
	if err := s.revokeShareLinks(r.Context(), user.ID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to revoke share links")
		return
	}
	s.dropUserSockets(user.ID)
	s.logAudit(r.Context(), user.ID, "", "profile.password_changed", "changed password; other sessions revoked", clientIP(r))
	return user, true
}

type resetCodeResponse struct {
	Code      string    `json:"code"`
	ExpiresAt time.Time `json:"expires_at"`
	SMSSent   bool      `json:"sms_sent"`
	SMSNote   string    `json:"sms_note,omitempty"`
}

// issueResetCode replaces any unused reset code of the target with a new one
// valid for resetCodeTTL and returns its display form.
func (s *Server) issueResetCode(ctx context.Context, targetID, issuerID string) (string, time.Time, error) {
	raw, err := auth.RandomCode(resetCodeLen)
	if err != nil {
		return "", time.Time{}, err
	}
	expires := time.Now().Add(resetCodeTTL)
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return "", time.Time{}, err
	}
	defer tx.Rollback(ctx)
	if _, err := tx.Exec(ctx,
		`DELETE FROM password_reset_codes WHERE user_id = $1 AND used_at IS NULL`, targetID); err != nil {
		return "", time.Time{}, err
	}
	if _, err := tx.Exec(ctx, `
		INSERT INTO password_reset_codes (user_id, issued_by, code_hash, expires_at)
		VALUES ($1, $2, $3, $4)`, targetID, issuerID, auth.MACCode(s.resetKey(), raw), expires); err != nil {
		return "", time.Time{}, err
	}
	if err := tx.Commit(ctx); err != nil {
		return "", time.Time{}, err
	}
	return auth.FormatCode(raw), expires, nil
}

// respondResetCode issues a code for target and writes the response, with the
// opt-in SMS delivery. Authorization is the caller's job.
func (s *Server) respondResetCode(w http.ResponseWriter, r *http.Request, issuerID, targetID, auditFamily string) {
	var req struct {
		SendSMS bool `json:"send_sms"`
	}
	if r.Body != nil && r.ContentLength != 0 {
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			writeError(w, http.StatusBadRequest, "invalid request body")
			return
		}
	}
	if !s.allowKey(w, "resetcode:issue:"+issuerID, resetIssuePerUser, resetIssueWindow) {
		return
	}
	var phone *string
	if err := s.Pool.QueryRow(r.Context(), `SELECT phone FROM users WHERE id = $1`, targetID).Scan(&phone); err != nil {
		writeError(w, http.StatusNotFound, "user not found")
		return
	}
	code, expires, err := s.issueResetCode(r.Context(), targetID, issuerID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue reset code")
		return
	}
	resp := resetCodeResponse{Code: code, ExpiresAt: expires}
	if req.SendSMS {
		switch {
		case !s.SMSEnabled():
			resp.SMSNote = "SMS is not configured on this server"
		case phone == nil || *phone == "":
			resp.SMSNote = "the user has no phone number"
		default:
			msg := fmt.Sprintf("Orbitly password reset code: %s (valid 30 minutes). Ignore if you did not ask for this.", code)
			if err := s.sendSMS(r.Context(), *phone, msg); err != nil {
				resp.SMSNote = "SMS delivery failed"
			} else {
				resp.SMSSent = true
			}
		}
	}
	s.logAudit(r.Context(), issuerID, auditFamily, "account.reset_code_issued",
		fmt.Sprintf("issued password reset code for user %s (sms=%t)", targetID, resp.SMSSent), clientIP(r))
	s.notifyAccount(r.Context(), targetID, "Password reset code created",
		"Someone who manages your account created a code to set a new password for it. If you did not ask for this, change your password: that cancels the code.")
	writeJSON(w, http.StatusCreated, resp)
}

// AdminIssueResetCode lets a platform admin issue a reset code for any other
// account. The code is returned once and stored only as an HMAC.
func (s *Server) AdminIssueResetCode(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	target := chi.URLParam(r, "id")
	if target == claims.UserID {
		writeError(w, http.StatusBadRequest, "use change password for your own account")
		return
	}
	var fid *string
	if err := s.Pool.QueryRow(r.Context(), `SELECT family_id FROM users WHERE id = $1`, target).Scan(&fid); err != nil {
		writeError(w, http.StatusNotFound, "user not found")
		return
	}
	af := ""
	if fid != nil {
		af = *fid
	}
	s.respondResetCode(w, r, claims.UserID, target, af)
}

// FamilyIssueResetCode lets a family admin issue a reset code for a child account
// the family manages (see familyResetRight). For anybody else in the family the
// answer names who can help.
func (s *Server) FamilyIssueResetCode(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	target := chi.URLParam(r, "id")
	var callerFamily *string
	var callerRole models.Role
	if err := s.Pool.QueryRow(r.Context(), `SELECT family_id, role FROM users WHERE id = $1`, claims.UserID).
		Scan(&callerFamily, &callerRole); err != nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	if callerFamily == nil || callerRole != models.RoleAdmin {
		writeError(w, http.StatusForbidden, "family admin role required")
		return
	}
	if target == claims.UserID {
		writeError(w, http.StatusBadRequest, "use change password for your own account")
		return
	}
	visible, allowed, err := familyResetRight(r.Context(), s.Pool, claims.UserID, target)
	if err != nil || !visible {
		// Same answer for "no such user" and "not yours": no probing of ids.
		writeError(w, http.StatusNotFound, "member not found")
		return
	}
	if !allowed {
		writeJSON(w, http.StatusForbidden, map[string]string{
			"error": "Family admins can only create a reset code for a child account that was set up in this family and is in no other circle. Ask the person who runs your Orbitly server to create the code.",
			"code":  "server_admin_required",
		})
		return
	}
	s.respondResetCode(w, r, claims.UserID, target, *callerFamily)
}

// ResetPassword redeems an admin-issued reset code: POST /auth/password/reset
// {email, code, new_password}. Every failure is the same 400, whether the
// email is unknown, the code wrong, expired or used. On success the password
// changes, all sessions and device ingest keys are revoked, passkeys are removed
// and other unused codes die. TOTP, if enabled, still applies at the next login.
func (s *Server) ResetPassword(w http.ResponseWriter, r *http.Request) {
	if !s.allowAuth(w, authIPKey("pwreset", clientIP(r)), resetRedeemPerIP, resetRedeemWindow) {
		return
	}
	var req struct {
		Email       string `json:"email"`
		Code        string `json:"code"`
		NewPassword string `json:"new_password"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.Email = trimmedLower(req.Email)
	code := auth.NormalizeCode(req.Code)
	if req.Email == "" || code == "" || req.NewPassword == "" {
		writeError(w, http.StatusBadRequest, "email, code and new_password are required")
		return
	}
	if len(req.NewPassword) < minPasswordLength || len(req.NewPassword) > auth.MaxPasswordLength {
		writeError(w, http.StatusBadRequest, fmt.Sprintf("password must be %d-%d characters", minPasswordLength, auth.MaxPasswordLength))
		return
	}
	failKey := "pwreset:fail:" + req.Email + "|" + limiterIP(clientIP(r))
	attempt, ok := s.beginGuess(w, failKey, resetFailsPerKey, resetRedeemWindow)
	if !ok {
		return
	}
	defer attempt.done()
	userID, err := s.redeemResetCode(r.Context(), req.Email, code, req.NewPassword)
	if errors.Is(err, errBadResetCode) {
		attempt.wrong()
		s.logAudit(r.Context(), "", "", "auth.password_reset_failed", "password reset failed", clientIP(r))
		writeError(w, http.StatusBadRequest, "invalid or expired reset code")
		return
	}
	if errors.Is(err, errSamePassword) {
		writeError(w, http.StatusBadRequest, errSamePassword.Error())
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to reset password")
		return
	}
	if s.AuthLimit != nil {
		s.AuthLimit.Reset(failKey)
	}
	// Before the phones are cut off, or they could not be told.
	s.notifyAccount(r.Context(), userID, "Your password was changed",
		"A new password was set for your account with a reset code. If this was not you, contact the person who runs your Orbitly server at once.")
	if err := s.cutOffPhones(r.Context(), userID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to revoke device keys")
		return
	}
	if err := s.revokeShareLinks(r.Context(), userID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to revoke share links")
		return
	}
	s.dropUserSockets(userID)
	s.logAudit(r.Context(), userID, "", "auth.password_reset", "password reset with admin-issued code", clientIP(r))
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

// redeemResetCode consumes the code and sets the new password in one
// transaction (a failure after consumption rolls the consumption back).
func (s *Server) redeemResetCode(ctx context.Context, email, code, newPassword string) (string, error) {
	if strings.ContainsRune(email, 0) {
		return "", errBadResetCode // no account has a NUL in its email
	}
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return "", err
	}
	defer tx.Rollback(ctx)
	var userID string
	var issuerID *string
	err = tx.QueryRow(ctx, `
		UPDATE password_reset_codes c SET used_at = now()
		FROM users u
		WHERE u.id = c.user_id AND u.email = $1 AND c.code_hash = $2
		  AND c.used_at IS NULL AND c.expires_at > now()
		RETURNING c.user_id, c.issued_by`, email, auth.MACCode(s.resetKey(), code)).Scan(&userID, &issuerID)
	if errors.Is(err, pgx.ErrNoRows) {
		return "", errBadResetCode
	}
	if err != nil {
		return "", err
	}
	if ok, err := resetIssuerStillAllowed(ctx, tx, issuerID, userID); err != nil {
		return "", err
	} else if !ok {
		return "", errBadResetCode
	}
	// Returning rolls the transaction back, so the code stays usable.
	same, err := samePassword(ctx, tx, userID, newPassword)
	if err != nil {
		return "", err
	}
	if same {
		return "", errSamePassword
	}
	hash, err := auth.HashPassword(newPassword)
	if err != nil {
		return "", err
	}
	if err := lockSignIns(ctx, tx, userID); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx, `
		UPDATE users SET password_hash = $2, token_version = token_version + 1, updated_at = now()
		WHERE id = $1`, userID, hash); err != nil {
		return "", err
	}
	if _, err := tx.Exec(ctx,
		`UPDATE refresh_sessions SET revoked_at = now() WHERE user_id = $1 AND revoked_at IS NULL`, userID); err != nil {
		return "", err
	}
	if err := removePasskeys(ctx, tx, userID); err != nil {
		return "", err
	}
	return userID, tx.Commit(ctx)
}

// removePasskeys goes with a password set by, or with a code from, somebody else:
// such a reset is how an intruder is thrown out, and a passkey they added signs in
// without the password.
func removePasskeys(ctx context.Context, db execer, userID string) error {
	_, err := db.Exec(ctx, `DELETE FROM passkey_credentials WHERE user_id = $1`, userID)
	return err
}

var errSamePassword = errors.New("new password must be different from the current password")

// samePassword says whether newPassword is the one the account already has. A
// reset must change it: cutOffPhones lifts the locks on saved passwords, which
// is only safe once a saved password no longer works.
func samePassword(ctx context.Context, q interface {
	QueryRow(context.Context, string, ...any) pgx.Row
}, userID, newPassword string) (bool, error) {
	var hash string
	err := q.QueryRow(ctx, `SELECT password_hash FROM users WHERE id = $1`, userID).Scan(&hash)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	same, _ := auth.VerifyPassword(newPassword, hash)
	return same, nil
}
