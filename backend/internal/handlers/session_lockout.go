package handlers

import (
	"context"
	"net/http"

	"github.com/jackc/pgx/v5"

	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
)

// Signing a phone out so that it stays out. The app keeps the password by
// default ("Keep me signed in") and signs in again by itself when its refresh
// token is refused, so revoking tokens alone never locked a lost phone out.
// When a person ends a sign-in from elsewhere, the server therefore also
//   - refuses the access tokens of that sign-in at once,
//   - suspends the reporting key of its phone, and
//   - remembers the app install (sign_in_locks) and refuses automatic sign-ins
//     from it until somebody types the password.
//
// A person with the password (typed, or dug out of the phone's storage) can
// always sign in: against that only a password change helps.

// refresh_sessions.ended_by values.
const (
	endedByUser   = "user"
	endedByAdmin  = "admin"
	endedByAll    = "logout_all"
	endedByLogout = "logout" // this device signed itself out: no lock
)

const (
	codeSignedOut    = "signed_out"
	signedOutMessage = "This phone was signed out of your account. Enter your password again."
)

// legacySilentWindowSeconds: apps up to 0.26.50 do not say whether a password was
// typed. Their first sign-in after a lock is refused, which makes them delete the
// saved password and show the sign-in page. Attempts in this short time after it
// (another part of the same app) are refused as well; later ones are a person.
const legacySilentWindowSeconds = 3

// signOutSessions ends sign-ins on somebody's behalf and locks their phones out.
// Returns how many sign-ins were still open.
func (s *Server) signOutSessions(ctx context.Context, families []string, by string) (int, error) {
	if len(families) == 0 {
		return 0, nil
	}
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback(ctx)
	ended, err := endFamilies(ctx, tx, families, by)
	if err != nil {
		return 0, err
	}
	fams := make([]string, 0, len(ended))
	for f := range ended {
		fams = append(fams, f)
	}
	// An install that meanwhile has a newer, live sign-in is not the one that
	// was signed out; leave it alone.
	const gone = `
		WITH f AS (
		  SELECT family_id, user_id, COALESCE(max(client_key), '') AS key,
		         bool_or(COALESCE(user_agent, '') ILIKE '%dart%') AS app
		  FROM refresh_sessions WHERE family_id = ANY($1) GROUP BY family_id, user_id
		), g AS (
		  SELECT * FROM f WHERE key = '' OR NOT EXISTS (
		    SELECT 1 FROM refresh_sessions l WHERE l.user_id = f.user_id AND l.client_key = f.key
		      AND l.used_at IS NULL AND l.revoked_at IS NULL AND l.expires_at > now())
		)`
	// A phone that has not been opened since the server learned to tie devices to
	// installs is not linked (install_id ''). If the signed-out app has no linked
	// device, such a phone may be the one: suspend it too. Should it be another
	// phone of the same user, it resumes when the app is next opened there.
	rows, err := tx.Query(ctx, gone+`
		UPDATE devices d SET ingest_key_suspended_at = now() FROM g
		WHERE d.user_id = g.user_id AND d.ingest_key_hash IS NOT NULL AND d.ingest_key_suspended_at IS NULL
		  AND ((g.key <> '' AND d.install_id = g.key)
		    OR ((g.key <> '' OR g.app) AND d.install_id = '' AND NOT EXISTS (
		          SELECT 1 FROM devices x WHERE x.user_id = g.user_id AND g.key <> '' AND x.install_id = g.key)))
		RETURNING d.id::text`, fams)
	if err != nil {
		return 0, err
	}
	devices, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return 0, err
	}
	if _, err := tx.Exec(ctx, gone+`
		INSERT INTO sign_in_locks (user_id, install_id)
		SELECT DISTINCT user_id, key FROM g WHERE key <> ''
		ON CONFLICT (user_id, install_id) DO UPDATE SET refused_at = NULL`, fams); err != nil {
		return 0, err
	}
	if err := tx.Commit(ctx); err != nil {
		return 0, err
	}
	for f, user := range ended {
		s.dropSessionSockets(user, f)
	}
	for _, d := range devices {
		s.Direct.CloseDevice(d)
	}
	return len(ended), nil
}

// endFamilies revokes the open tokens of the families and returns family -> user.
func endFamilies(ctx context.Context, tx pgx.Tx, families []string, by string) (map[string]string, error) {
	ended := map[string]string{}
	// Twice: a refresh in flight holds the row lock the first pass waits for,
	// and its new token is only visible to the second.
	for i := 0; i < 2; i++ {
		rows, err := tx.Query(ctx, `
			UPDATE refresh_sessions SET revoked_at = now(), ended_by = $2
			WHERE family_id = ANY($1) AND revoked_at IS NULL
			RETURNING family_id, user_id::text`, families, by)
		if err != nil {
			return nil, err
		}
		var fam, user string
		if _, err := pgx.ForEachRow(rows, []any{&fam, &user}, func() error { ended[fam] = user; return nil }); err != nil {
			return nil, err
		}
	}
	return ended, nil
}

// signOutOwnSession is the ordinary sign-out of the calling device: its sign-in
// and its phone's reporting key, nothing else, and no lock.
func (s *Server) signOutOwnSession(r *http.Request, userID, family string) (int, error) {
	ctx := r.Context()
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback(ctx)
	ended, err := endFamilies(ctx, tx, []string{family}, endedByLogout)
	if err != nil {
		return 0, err
	}
	rows, err := tx.Query(ctx, `
		UPDATE devices SET ingest_key_hash = NULL, ingest_key_expires_at = NULL, ingest_key_suspended_at = NULL
		WHERE user_id = $1 AND ingest_key_hash IS NOT NULL
		  AND (id::text = $2 OR (install_id <> '' AND install_id = (
		        SELECT max(client_key) FROM refresh_sessions WHERE family_id = $3 AND user_id = $1)))
		RETURNING id::text`, userID, middleware.DeviceIDHeader(r), family)
	if err != nil {
		return 0, err
	}
	devices, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return 0, err
	}
	if err := tx.Commit(ctx); err != nil {
		return 0, err
	}
	s.dropSessionSockets(userID, family)
	for _, d := range devices {
		s.Direct.CloseDevice(d)
	}
	return len(ended), nil
}

// signOutEverywhere ends every sign-in of the user, suspends every reporting
// key and locks every known app install except the caller's own (that app
// deletes its saved password itself).
func (s *Server) signOutEverywhere(ctx context.Context, userID, ownInstall string) error {
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	for i := 0; i < 2; i++ { // twice: see endFamilies
		if _, err := tx.Exec(ctx, `
			UPDATE refresh_sessions SET revoked_at = now(), ended_by = $2
			WHERE user_id = $1 AND revoked_at IS NULL`, userID, endedByAll); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(ctx, `
		UPDATE devices SET ingest_key_suspended_at = now()
		WHERE user_id = $1 AND ingest_key_hash IS NOT NULL AND ingest_key_suspended_at IS NULL`, userID); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `
		INSERT INTO sign_in_locks (user_id, install_id)
		SELECT $1::uuid, k FROM (
		  SELECT client_key AS k FROM refresh_sessions WHERE user_id = $1 AND client_key IS NOT NULL
		  UNION SELECT install_id FROM devices WHERE user_id = $1) i
		WHERE k <> '' AND k <> $2
		ON CONFLICT (user_id, install_id) DO UPDATE SET refused_at = NULL`, userID, ownInstall); err != nil {
		return err
	}
	if err := tx.Commit(ctx); err != nil {
		return err
	}
	s.Direct.CloseUser(userID)
	return nil
}

// signOutInstall ends the sign-ins of the app install a deleted device belonged
// to, unless that is the caller's own.
func (s *Server) signOutInstall(ctx context.Context, userID, install, ownSession, ownInstall string) error {
	if install == "" || install == ownInstall {
		return nil
	}
	rows, err := s.Pool.Query(ctx, `
		SELECT DISTINCT family_id FROM refresh_sessions
		WHERE user_id = $1 AND client_key = $2 AND revoked_at IS NULL`, userID, install)
	if err != nil {
		return err
	}
	fams, err := pgx.CollectRows(rows, pgx.RowTo[string])
	if err != nil {
		return err
	}
	for _, f := range fams {
		if f == ownSession {
			return nil
		}
	}
	if _, err := s.signOutSessions(ctx, fams, endedByUser); err != nil {
		return err
	}
	// Also when no sign-in is open any more (swept as idle): the phone may still
	// hold the password.
	_, err = s.Pool.Exec(ctx, `
		INSERT INTO sign_in_locks (user_id, install_id) VALUES ($1, $2)
		ON CONFLICT (user_id, install_id) DO UPDATE SET refused_at = NULL`, userID, install)
	return err
}

// savedPasswordRefused decides whether a sign-in with the right password must be
// refused because the install is locked and nobody typed that password. mode is
// the app's own statement ("typed", "silent", or "" from older apps).
func (s *Server) savedPasswordRefused(ctx context.Context, userID, install, mode string) (bool, error) {
	var refused bool
	switch {
	case s.Pool == nil || mode == "typed":
		return false, nil
	case mode == "silent":
		// Also refused: an install the server has never seen while some phone of
		// this user is locked. An iPhone keeps the saved password when the app is
		// removed and installed again, but gets a new install id.
		err := s.Pool.QueryRow(ctx, `
			SELECT EXISTS (SELECT 1 FROM sign_in_locks WHERE user_id = $1 AND install_id = $2)
			    OR (EXISTS (SELECT 1 FROM sign_in_locks WHERE user_id = $1)
			        AND NOT EXISTS (SELECT 1 FROM refresh_sessions WHERE user_id = $1 AND client_key = $2)
			        AND NOT EXISTS (SELECT 1 FROM devices WHERE user_id = $1 AND install_id = $2 AND install_id <> ''))`,
			userID, install).Scan(&refused)
		return refused, err
	case install == "":
		return false, nil // a browser, or an app too old to name its install
	}
	tag, err := s.Pool.Exec(ctx, `
		UPDATE sign_in_locks SET refused_at = COALESCE(refused_at, now())
		WHERE user_id = $1 AND install_id = $2
		  AND (refused_at IS NULL OR refused_at > now() - make_interval(secs => $3))`,
		userID, install, legacySilentWindowSeconds)
	return tag.RowsAffected() > 0, err
}

// refuseRefresh answers a refresh with a dead token. When a person ended that
// sign-in, the install presenting it is locked (again): this also catches a phone
// whose install id was not known when it was signed out, and an older app whose
// refused sign-in got lost on the way. The code tells newer apps to delete the
// saved password. Skipped once the install has a newer live sign-in, so a stale
// token turning up later cannot disturb it.
func (s *Server) refuseRefresh(w http.ResponseWriter, r *http.Request, userID, jti string) {
	body := map[string]string{"error": "invalid refresh token"}
	if s.Pool != nil && jti != "" {
		install := installIDHeader(r)
		var signedOut bool
		err := s.Pool.QueryRow(r.Context(), `
			SELECT EXISTS (SELECT 1 FROM refresh_sessions
			               WHERE jti = $1 AND user_id = $2 AND ended_by IN ('user', 'admin', 'logout_all'))
			   AND NOT EXISTS (SELECT 1 FROM refresh_sessions
			                   WHERE user_id = $2 AND client_key = $3 AND used_at IS NULL AND revoked_at IS NULL AND expires_at > now())`,
			jti, userID, install).Scan(&signedOut)
		if err != nil {
			// Not a verdict the app may act on by signing in again: let it retry.
			writeError(w, http.StatusServiceUnavailable, "temporarily unavailable")
			return
		}
		if signedOut {
			body["code"] = codeSignedOut
			if install != "" {
				if _, err := s.Pool.Exec(r.Context(), `
					INSERT INTO sign_in_locks (user_id, install_id) VALUES ($1, $2)
					ON CONFLICT (user_id, install_id) DO UPDATE SET refused_at = NULL`, userID, install); err != nil {
					writeError(w, http.StatusServiceUnavailable, "temporarily unavailable")
					return
				}
			}
		}
	}
	writeJSON(w, http.StatusUnauthorized, body)
}
