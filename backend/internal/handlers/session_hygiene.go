package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"time"

	"github.com/jackc/pgx/v5"

	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/TheTractorHacker/openfamily/backend/internal/models"
)

// Sign-in hygiene: an app install that signs in again replaces its previous
// sign-in, idle sign-ins expire, and a user cannot pile up unlimited ones.

const (
	defaultSessionIdleDays = 14
	defaultMaxSessions     = 20
	sessionSweepInterval   = time.Hour
)

type securitySettings struct {
	SessionIdleDays    int `json:"session_idle_days"`
	MaxSessionsPerUser int `json:"max_sessions_per_user"`
}

func (s *Server) loadSecuritySettings(ctx context.Context) securitySettings {
	out := securitySettings{defaultSessionIdleDays, defaultMaxSessions}
	if s.Pool == nil {
		return out
	}
	_ = s.Pool.QueryRow(ctx, `SELECT session_idle_days, max_sessions_per_user FROM security_settings WHERE id = 1`).
		Scan(&out.SessionIdleDays, &out.MaxSessionsPerUser)
	return out
}

// installIDHeader returns X-Install-Id when well formed, else "".
func installIDHeader(r *http.Request) string { return middleware.InstallIDHeader(r) }

// sessionActiveAt is when a sign-in was last active: its newest refresh token
// or, for a phone, the last report of the device of the same app install. A
// phone that lies unopened refreshes nothing but keeps reporting with its own
// key. Only that install's sign-in profits, and only while the key is good.
// Use in a query over refresh_sessions rs grouped by rs.family_id, rs.user_id.
const sessionActiveAt = `GREATEST(max(rs.created_at), (
	SELECT max(d.last_seen) FROM devices d
	WHERE d.user_id = rs.user_id AND d.install_id <> '' AND d.install_id = max(rs.client_key)
	  AND d.ingest_key_hash IS NOT NULL AND d.ingest_key_suspended_at IS NULL
	  AND (d.ingest_key_expires_at IS NULL OR d.ingest_key_expires_at > now())))`

// maybeReportingSQL is true for a sign-in of the app that has no linked device
// while the user has a phone, not linked to any install yet, that reported in the
// last $1 days: they may belong together, so the sign-in is not called idle. Same
// use as sessionActiveAt, with the days as the given placeholder.
func maybeReportingSQL(days string) string {
	return `(` + phoneAppSQL + `
	  AND NOT EXISTS (SELECT 1 FROM devices x WHERE x.user_id = rs.user_id AND x.install_id <> '' AND x.install_id = max(rs.client_key))
	  AND EXISTS (SELECT 1 FROM devices d WHERE d.user_id = rs.user_id AND d.install_id = '' AND d.platform <> 'web'
	    AND d.ingest_key_hash IS NOT NULL AND d.ingest_key_suspended_at IS NULL
	    AND (d.ingest_key_expires_at IS NULL OR d.ingest_key_expires_at > now())
	    AND d.last_seen >= now() - make_interval(days => ` + days + `)))`
}

// openSession opens a sign-in for somebody whose credentials were just checked.
// mode says where they came from (see savedPasswordRefused). The check for a
// signed-out phone and the new sign-in are one step with respect to every
// sign-out (lockSignIns): either the sign-out comes first and is seen here, or it
// finds the new sign-in. The error covers credentials changed in the meantime.
func (s *Server) openSession(r *http.Request, user models.User, mode string) (jti string, refused bool, err error) {
	if jti, err = newTokenID(); err != nil {
		return "", false, err
	}
	ctx := r.Context()
	max := s.loadSecuritySettings(ctx).MaxSessionsPerUser
	err = s.withSignInLock(ctx, user.ID, func(tx pgx.Tx) error {
		var version int
		if err := tx.QueryRow(ctx, `SELECT token_version FROM users WHERE id = $1`, user.ID).Scan(&version); err != nil {
			return err
		}
		if version != user.TokenVersion {
			return errors.New("credentials changed during sign-in")
		}
		if refused, err = savedPasswordRefused(ctx, tx, user.ID, installIDHeader(r), mode); err != nil || refused {
			return err
		}
		if err := createRefreshSession(ctx, tx, user.ID, jti, time.Now().Add(s.TM.RefreshTTL())); err != nil {
			return err
		}
		if err := tagSession(r, tx, jti); err != nil {
			return err
		}
		return tagSessionClient(r, tx, user.ID, jti, max)
	})
	return jti, refused, err
}

// tagSessionClient stores the client key on a fresh sign-in, revokes the
// user's older sign-ins from the same install, lifts that install's lock, and trims
// the oldest sign-ins when the user has more than max. The caller holds lockSignIns
// and has passed savedPasswordRefused.
func tagSessionClient(r *http.Request, tx pgx.Tx, userID, jti string, max int) error {
	ctx := r.Context()
	if key := installIDHeader(r); key != "" {
		if _, err := tx.Exec(ctx, `UPDATE refresh_sessions SET client_key = $2 WHERE jti = $1`, jti, key); err != nil {
			return err
		}
		// By FAMILY: refresh tokens rotate (new jti, same family), so every
		// row of every older family from this install is revoked, not only
		// the row that happens to carry the key.
		if _, err := tx.Exec(ctx, `
			UPDATE refresh_sessions SET revoked_at = now()
			WHERE user_id = $1 AND revoked_at IS NULL
			  AND family_id IN (SELECT family_id FROM refresh_sessions WHERE user_id = $1 AND client_key = $2)
			  AND family_id <> (SELECT family_id FROM refresh_sessions WHERE jti = $3)`, userID, key, jti); err != nil {
			return err
		}
		// Somebody proved who they are on this install: the lock is served.
		if _, err := tx.Exec(ctx, `DELETE FROM sign_in_locks WHERE user_id = $1 AND install_id = $2`, userID, key); err != nil {
			return err
		}
	}
	_, err := tx.Exec(ctx, `
		UPDATE refresh_sessions SET revoked_at = now()
		WHERE revoked_at IS NULL AND user_id = $1 AND family_id IN (
		  SELECT rs.family_id FROM refresh_sessions rs
		  WHERE rs.user_id = $1
		  GROUP BY rs.family_id, rs.user_id
		  HAVING bool_or(rs.used_at IS NULL AND rs.revoked_at IS NULL AND rs.expires_at > now())
		  ORDER BY `+sessionActiveAt+` DESC OFFSET $2)`, userID, max)
	return err
}

// SweepIdleSessions revokes sign-ins with no activity (sessionActiveAt) for
// idle days, except those that may belong to a reporting phone.
func (s *Server) SweepIdleSessions(ctx context.Context) (int64, error) {
	days := s.loadSecuritySettings(ctx).SessionIdleDays
	tag, err := s.Pool.Exec(ctx, `
		UPDATE refresh_sessions SET revoked_at = now()
		WHERE revoked_at IS NULL AND family_id IN (
		  SELECT rs.family_id FROM refresh_sessions rs
		  GROUP BY rs.family_id, rs.user_id
		  HAVING max(rs.created_at) < now() - make_interval(days => $1)
		     AND `+sessionActiveAt+` < now() - make_interval(days => $1)
		     AND NOT `+maybeReportingSQL("$1")+`)`, days)
	if err != nil {
		return 0, err
	}
	return tag.RowsAffected(), nil
}

// RunSessionSweep blocks until ctx is cancelled, sweeping idle sign-ins and
// long-expired rows on a timer.
func (s *Server) RunSessionSweep(ctx context.Context) {
	t := time.NewTicker(sessionSweepInterval)
	defer t.Stop()
	for {
		_, _ = s.SweepIdleSessions(ctx)
		_ = s.refreshSessions().Purge(ctx)
		select {
		case <-ctx.Done():
			return
		case <-t.C:
		}
	}
}

// AdminGetSecuritySettings is GET /api/admin/settings/security.
func (s *Server) AdminGetSecuritySettings(w http.ResponseWriter, r *http.Request) {
	writeJSON(w, http.StatusOK, map[string]any{
		"settings": s.loadSecuritySettings(r.Context()),
		"defaults": securitySettings{defaultSessionIdleDays, defaultMaxSessions},
	})
}

// AdminPutSecuritySettings is PUT /api/admin/settings/security.
func (s *Server) AdminPutSecuritySettings(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	var req securitySettings
	if err := json.NewDecoder(http.MaxBytesReader(w, r.Body, 1<<10)).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid JSON")
		return
	}
	if req.SessionIdleDays < 1 || req.SessionIdleDays > 365 {
		writeError(w, http.StatusBadRequest, "session_idle_days must be between 1 and 365")
		return
	}
	if req.MaxSessionsPerUser < 1 || req.MaxSessionsPerUser > 500 {
		writeError(w, http.StatusBadRequest, "max_sessions_per_user must be between 1 and 500")
		return
	}
	if _, err := s.Pool.Exec(r.Context(), `
		UPDATE security_settings SET session_idle_days = $1, max_sessions_per_user = $2, updated_at = now() WHERE id = 1`,
		req.SessionIdleDays, req.MaxSessionsPerUser); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to save")
		return
	}
	s.logAudit(r.Context(), claims.UserID, "", "admin.security_settings",
		fmt.Sprintf("sessions: idle %d days, max %d per user", req.SessionIdleDays, req.MaxSessionsPerUser), clientIP(r))
	writeJSON(w, http.StatusOK, map[string]any{"settings": req})
}
