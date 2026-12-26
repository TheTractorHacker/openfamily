package handlers

import (
	"encoding/json"
	"net/http"
	"strings"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/go-chi/chi/v5"
)

const maxUserAgentLen = 256

type sessionOut struct {
	ID         string    `json:"id"`
	CreatedAt  time.Time `json:"created_at"`
	LastUsedAt time.Time `json:"last_used_at"`
	ExpiresAt  time.Time `json:"expires_at"`
	UserAgent  string    `json:"user_agent"`
}

// tagSession records the client's User-Agent and app install on a freshly
// created refresh family.
func tagSession(r *http.Request, db execer, jti string) error {
	ua := r.UserAgent()
	if len(ua) > maxUserAgentLen {
		ua = ua[:maxUserAgentLen]
	}
	ua = strings.ToValidUTF8(ua, "") // the database refuses anything else
	_, err := db.Exec(r.Context(), `
		UPDATE refresh_sessions SET user_agent = $2, client_key = COALESCE(client_key, NULLIF($3, ''))
		WHERE jti = $1`, jti, ua, installIDHeader(r))
	return err
}

// ListSessions returns the caller's active refresh-token families (one per
// signed-in device/login). The id is the family id and is what
// DELETE /auth/sessions/{id} takes. "last_used_at" is the latest token
// rotation (the client refreshes about every access-token lifetime) or, for a
// phone, its latest report if that is newer.
func (s *Server) ListSessions(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	rows, err := s.Pool.Query(r.Context(), `
		SELECT rs.family_id, min(rs.created_at), `+sessionActiveAt+`, max(rs.expires_at), COALESCE(max(rs.user_agent), '')
		FROM refresh_sessions rs
		WHERE rs.user_id = $1
		GROUP BY rs.family_id, rs.user_id
		HAVING bool_or(rs.used_at IS NULL AND rs.revoked_at IS NULL AND rs.expires_at > now())
		ORDER BY 3 DESC
		LIMIT 100`, claims.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to list sessions")
		return
	}
	defer rows.Close()
	out := []sessionOut{}
	for rows.Next() {
		var o sessionOut
		if err := rows.Scan(&o.ID, &o.CreatedAt, &o.LastUsedAt, &o.ExpiresAt, &o.UserAgent); err != nil {
			writeError(w, http.StatusInternalServerError, "failed to read sessions")
			return
		}
		out = append(out, o)
	}
	if rows.Err() != nil {
		writeError(w, http.StatusInternalServerError, "failed to list sessions")
		return
	}
	writeJSON(w, http.StatusOK, out)
}

// CurrentSession tells the caller which session (refresh family) they are using, so apps can mark
// "This device". The client sends its own refresh token; it must be valid and belong to the caller.
// POST /auth/sessions/current {"refresh_token": "..."} -> {"id": "<family id>"}
func (s *Server) CurrentSession(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	var body struct {
		RefreshToken string `json:"refresh_token"`
	}
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 8<<10)).Decode(&body); err != nil || body.RefreshToken == "" {
		writeError(w, http.StatusBadRequest, "refresh_token required")
		return
	}
	rc, err := s.TM.Parse(body.RefreshToken, auth.RefreshToken)
	if err != nil || rc.UserID != claims.UserID || rc.ID == "" {
		writeError(w, http.StatusNotFound, "session not found")
		return
	}
	var id string
	err = s.Pool.QueryRow(r.Context(), `
		SELECT family_id FROM refresh_sessions
		WHERE jti = $1 AND user_id = $2 AND revoked_at IS NULL`, rc.ID, claims.UserID).Scan(&id)
	if err != nil {
		writeError(w, http.StatusNotFound, "session not found")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"id": id})
}

// RevokeSession revokes one refresh family owned by the caller. Its refresh
// and access tokens stop working immediately, the reporting key of its phone is
// suspended, and that phone cannot sign in again with a saved password until
// somebody types it (see signOutSessions). Revoking one's own session is a plain
// sign-out of this device.
func (s *Server) RevokeSession(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	id := chi.URLParam(r, "id")
	if id == "" || len(id) > 64 {
		writeError(w, http.StatusNotFound, "session not found")
		return
	}
	var owned bool
	if err := s.Pool.QueryRow(r.Context(), `
		SELECT EXISTS (SELECT 1 FROM refresh_sessions WHERE family_id = $1 AND user_id = $2)`,
		id, claims.UserID).Scan(&owned); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to revoke session")
		return
	}
	n := 0
	var err error
	switch {
	case !owned:
	case id == claims.SessionID:
		n, err = s.signOutOwnSession(r, claims.UserID, id)
	default:
		n, err = s.signOutSessions(r.Context(), []string{id}, endedByUser)
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to revoke session")
		return
	}
	if n == 0 {
		writeError(w, http.StatusNotFound, "session not found")
		return
	}
	s.logAudit(r.Context(), claims.UserID, "", "auth.session_revoked", "revoked a session", clientIP(r))
	w.WriteHeader(http.StatusNoContent)
}

// LogoutAll ends every session of the caller, this one included: all refresh
// families are revoked, token_version is bumped (access tokens die at once),
// device ingest keys are suspended, live sockets are dropped, and no other phone
// can sign in again with a saved password until somebody types it.
func (s *Server) LogoutAll(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	if err := s.endAllSessions(r, claims.UserID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to log out")
		return
	}
	s.logAudit(r.Context(), claims.UserID, "", "auth.logout_all", "logged out of all sessions", clientIP(r))
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

// endAllSessions is the shared "kill everything" step.
func (s *Server) endAllSessions(r *http.Request, userID string) error {
	// The locks first: a phone refused because of the new token version must
	// already find itself locked when it tries its saved password.
	if err := s.signOutEverywhere(r.Context(), userID, installIDHeader(r)); err != nil {
		return err
	}
	if err := s.bumpTokenVersion(r.Context(), userID); err != nil {
		return err
	}
	if err := s.revokeShareLinks(r.Context(), userID); err != nil {
		return err
	}
	s.dropUserSockets(userID)
	return nil
}
