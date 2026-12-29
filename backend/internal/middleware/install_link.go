package middleware

import (
	"context"
	"net/http"
	"strings"

	"github.com/jackc/pgx/v5/pgxpool"
)

// HeaderInstallID names the app install (a random id the app keeps for its
// whole life on the phone). It is on every request of the app, sign-in included.
const HeaderInstallID = "X-Install-Id"

// ValidInstallID accepts 8-64 letters, digits and dashes (the app sends a
// random UUID).
func ValidInstallID(v string) bool {
	if len(v) < 8 || len(v) > 64 {
		return false
	}
	for _, ch := range v {
		switch {
		case ch >= '0' && ch <= '9', ch >= 'a' && ch <= 'z', ch >= 'A' && ch <= 'Z', ch == '-':
		default:
			return false
		}
	}
	return true
}

// InstallIDHeader returns X-Install-Id when well formed, else "".
func InstallIDHeader(r *http.Request) string {
	v := strings.TrimSpace(r.Header.Get(HeaderInstallID))
	if !ValidInstallID(v) {
		return ""
	}
	return v
}

// SessionSignedOut reports whether a person (the user, an admin, a logout)
// ended the sign-in an access token was minted from, or the server did because a
// spent refresh token of it was presented again (reused_at). Such a token must stop
// working at once instead of living out its 15 minutes: with it a phone could
// still obtain a new reporting key. An unknown or empty sid is not signed out.
func SessionSignedOut(ctx context.Context, pool *pgxpool.Pool, userID, sid string) (bool, error) {
	if sid == "" || pool == nil {
		return false, nil
	}
	var out bool
	err := pool.QueryRow(ctx, `
		SELECT EXISTS (SELECT 1 FROM refresh_sessions
		               WHERE family_id = $1 AND user_id = $2 AND ended_by IS NOT NULL)
		    OR EXISTS (SELECT 1 FROM refresh_sessions
		               WHERE family_id = $1 AND user_id = $2 AND reused_at IS NOT NULL)`, sid, userID).Scan(&out)
	return out, err
}

// LinkDeviceInstall records which app install a device row belongs to, so that
// signing out a session can also stop that phone's reporting. The caller names
// its own device and install and holds a live sign-in, so a suspended reporting
// key becomes valid again here: this is how a phone resumes after its owner
// typed the password. The sign-in is re-checked and locked in the statement, so a
// request racing a revocation cannot undo it.
func LinkDeviceInstall(ctx context.Context, pool *pgxpool.Pool, userID, deviceID, installID, sid string) error {
	if deviceID == "" || installID == "" || sid == "" {
		return nil
	}
	_, err := pool.Exec(ctx, `
		UPDATE devices SET install_id = $3, ingest_key_suspended_at = NULL
		WHERE id = $2::uuid AND user_id = $1
		  AND (install_id <> $3 OR ingest_key_suspended_at IS NOT NULL)
		  AND EXISTS (SELECT 1 FROM refresh_sessions
		              WHERE family_id = $4 AND user_id = $1 AND revoked_at IS NULL FOR SHARE)`,
		userID, deviceID, installID, sid)
	return err
}
