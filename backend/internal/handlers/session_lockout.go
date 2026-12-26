package handlers

import (
	"context"
	"net/http"
	"slices"

	"github.com/jackc/pgx/v5"

	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
)

// Signing a phone out so that it stays out. The app keeps the password by
// default ("Keep me signed in") and signs in again by itself when its refresh
// token is refused, so revoking tokens alone never locked a lost phone out.
// When a person ends a sign-in from elsewhere, the server therefore also
//   - refuses the access tokens of that sign-in at once,
//   - suspends its phone (devices.ingest_key_suspended_at): the reporting key is
//     refused and no push is sent to it, and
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
	// Ended by a person, and the password was changed since: no lock, see cutOffPhones.
	endedByPassword = "password"
)

// loginRequest.SignIn values.
const (
	signInTyped  = "typed"
	signInSilent = "silent"
)

const (
	codeSignedOut    = "signed_out"
	signedOutMessage = "This phone was signed out of your account. Enter your password again."
	// For apps up to 0.26.50, see savedPasswordRefused. Their sign-in page shows it as it is.
	signedOutUpdateMessage = "This phone was signed out of your account. Update the app, then sign in again."
)

// lockSignIns makes everything that opens or ends sign-ins of these users wait
// for each other until the transaction ends. It must come before the first
// statement that reads or locks refresh_sessions, devices or sign_in_locks: what
// is read after it is what the previous holder committed. Several users are locked
// in a fixed order, so that two callers cannot block each other.
func lockSignIns(ctx context.Context, tx pgx.Tx, users ...string) error {
	_, err := tx.Exec(ctx, `
		SELECT pg_advisory_xact_lock(k) FROM (
		  SELECT DISTINCT hashtextextended('signin:' || u::text, 0) AS k
		  FROM unnest($1::text[]::uuid[]) u ORDER BY 1) x`, users)
	return err
}

// withSignInLock runs fn in a transaction that holds lockSignIns. fn must use tx
// only: taking a second connection while holding the lock can exhaust the pool.
func (s *Server) withSignInLock(ctx context.Context, userID string, fn func(tx pgx.Tx) error) error {
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return err
	}
	defer tx.Rollback(ctx)
	if err := lockSignIns(ctx, tx, userID); err != nil {
		return err
	}
	if err := fn(tx); err != nil {
		return err
	}
	return tx.Commit(ctx)
}

// signOutResult is what a sign-out did in its transaction. Once that is committed,
// finishSignOut closes the live connections.
type signOutResult struct {
	ended   map[string]string // family -> user
	open    int               // how many of them were still open
	devices []string          // suspended
	unsure  []string          // users whose phone could not be told
	note    string            // audit text for unsure; "" = noteDeviceUnknown
}

// Audit texts of auth.phone_not_identified.
const (
	noteDeviceUnknown = "signed out, but could not tell which device it was: it may still report and receive notifications until that device is deleted or the user logs out everywhere"
	noteSignInUnknown = "device deleted, but could not tell which sign-in belongs to it: that phone stays signed in and may register again until its session is revoked"
)

func (s *Server) finishSignOut(ctx context.Context, res signOutResult) {
	for f, user := range res.ended {
		s.dropSessionSockets(user, f)
	}
	note := res.note
	if note == "" {
		note = noteDeviceUnknown
	}
	s.auditUnidentifiedPhones(ctx, res.unsure, note)
	for _, d := range res.devices {
		s.Direct.CloseDevice(d)
	}
}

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
	users, err := collectIDs(tx.Query(ctx,
		`SELECT DISTINCT user_id::text FROM refresh_sessions WHERE family_id = ANY($1)`, families))
	if err != nil {
		return 0, err
	}
	if err := lockSignIns(ctx, tx, users...); err != nil {
		return 0, err
	}
	res, err := signOutFamilies(ctx, tx, families, by)
	if err != nil {
		return 0, err
	}
	if err := tx.Commit(ctx); err != nil {
		return 0, err
	}
	s.finishSignOut(ctx, res)
	return res.open, nil
}

// signOutFamilies is the database part of signOutSessions. The caller holds
// lockSignIns for the users concerned.
func signOutFamilies(ctx context.Context, tx pgx.Tx, families []string, by string) (signOutResult, error) {
	var res signOutResult
	var err error
	if res.ended, res.open, err = endFamilies(ctx, tx, families, by); err != nil {
		return res, err
	}
	fams := make([]string, 0, len(res.ended))
	for f := range res.ended {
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
	if res.devices, err = collectIDs(tx.Query(ctx, gone+`
		UPDATE devices d SET ingest_key_suspended_at = now() FROM g
		WHERE d.user_id = g.user_id AND d.ingest_key_suspended_at IS NULL
		  AND g.key <> '' AND d.install_id = g.key
		RETURNING d.id::text`, fams)); err != nil {
		return res, err
	}
	var loose []string
	if loose, res.unsure, err = suspendUnlinkedPhone(ctx, tx, fams); err != nil {
		return res, err
	}
	res.devices = append(res.devices, loose...)
	twins, err := suspendSamePushAddress(ctx, tx, res.devices)
	if err != nil {
		return res, err
	}
	res.devices = append(res.devices, twins...)
	_, err = tx.Exec(ctx, gone+`
		INSERT INTO sign_in_locks (user_id, install_id)
		SELECT DISTINCT user_id, key FROM g WHERE key <> ''
		ON CONFLICT (user_id, install_id) DO NOTHING`, fams)
	return res, err
}

func collectIDs(rows pgx.Rows, err error) ([]string, error) {
	if err != nil {
		return nil, err
	}
	return pgx.CollectRows(rows, pgx.RowTo[string])
}

// phoneAppSQL is true for a sign-in (refresh_sessions rs, grouped by family) made
// by the phone app and not by a browser.
const phoneAppSQL = `CASE WHEN COALESCE(max(rs.user_agent), '') = '' THEN COALESCE(max(rs.client_key), '') <> ''
	ELSE max(rs.user_agent) ILIKE '%dart%' END`

// looseSignInsSQL is the CTEs "app" (unexpired sign-ins of the app of the users
// selected by the given subquery) and "loose" (those no device is linked to).
// "ended" means by a person; sign-ins closed by the server itself are included,
// because such a phone may still be reporting.
func looseSignInsSQL(users string) string {
	return `app AS (
		  SELECT rs.family_id, rs.user_id, COALESCE(max(rs.client_key), '') AS key,
		         bool_or(rs.ended_by IS NOT NULL) AS ended,
		         bool_or(rs.used_at IS NULL AND rs.revoked_at IS NULL) AS live
		  FROM refresh_sessions rs
		  WHERE rs.user_id IN (` + users + `)
		  GROUP BY rs.family_id, rs.user_id
		  HAVING bool_or(rs.used_at IS NULL AND rs.expires_at > now()) AND ` + phoneAppSQL + `
		), loose AS (
		  SELECT * FROM app a WHERE a.key = '' OR NOT EXISTS (
		    SELECT 1 FROM devices x WHERE x.user_id = a.user_id AND x.install_id = a.key)
		)`
}

// installLiveSQL is true when the app install of a device (given alias) has a live
// sign-in.
func installLiveSQL(device string) string {
	return `EXISTS (SELECT 1 FROM refresh_sessions l WHERE l.user_id = ` + device + `.user_id AND ` + device + `.install_id <> ''
	  AND l.client_key = ` + device + `.install_id AND l.used_at IS NULL AND l.revoked_at IS NULL AND l.expires_at > now())`
}

// samePushAddressSQL is true for two devices (aliases d and o) with one push
// address: registrations of the same phone.
const samePushAddressSQL = `(o.user_id = d.user_id AND o.id <> d.id
	AND ((COALESCE(d.push_token, '') <> '' AND o.push_token = d.push_token)
	  OR (COALESCE(d.unifiedpush_endpoint, '') <> '' AND o.unifiedpush_endpoint = d.unifiedpush_endpoint)))`

// activePhoneSQL is true for a device (alias d) that may be reporting or getting
// pushes, unless it is an older registration of a phone that is signed in.
var activePhoneSQL = `(d.platform <> 'web' AND d.ingest_key_suspended_at IS NULL
	AND (d.ingest_key_hash IS NOT NULL OR ` + pushAddressSQL + `)
	AND NOT EXISTS (SELECT 1 FROM devices o WHERE ` + samePushAddressSQL + ` AND ` + installLiveSQL("o") + `))`

// strayPhoneSQL is true for an active device that may belong to a sign-in no device
// is linked to: it is not linked to an app install or, when the sign-in does not
// name its install either (keyless, an SQL condition), no live sign-in names
// the device's install. Sign-ins made by a password change or a two-factor change
// before 0.26.51 name none until the app's next refresh.
func strayPhoneSQL(keyless string) string {
	return `(` + activePhoneSQL + ` AND (d.install_id = '' OR (` + keyless + ` AND NOT ` + installLiveSQL("d") + `)))`
}

// suspendUnlinkedPhone deals with ended sign-ins of the app that no device is
// linked to. A phone not opened since the server learned to tie devices to
// installs has an empty install_id, or a sign-in that does not name the install; see
// strayPhoneSQL. It is taken for the signed-out one only when nothing
// else fits: it is the user's only such phone, no other app sign-in without a
// device is left, neither open nor closed by the server itself (such a phone
// may still be reporting), and the phone has no such closed sign-in of its own.
// Stopping the wrong phone would end its tracking
// unnoticed, so in every other case nothing is suspended and the user is returned
// in unsure.
func suspendUnlinkedPhone(ctx context.Context, tx pgx.Tx, families []string) (suspended, unsure []string, err error) {
	rows, err := tx.Query(ctx, `
		WITH `+looseSignInsSQL(`SELECT user_id FROM refresh_sessions WHERE family_id = ANY($1)`)+`, target AS (
		  SELECT * FROM loose t WHERE t.family_id = ANY($1)
		    AND (t.key = '' OR NOT EXISTS (SELECT 1 FROM app l WHERE l.user_id = t.user_id AND l.key = t.key AND l.live))
		)
		SELECT u.user_id::text,
		       EXISTS (SELECT 1 FROM loose o WHERE o.user_id = u.user_id AND NOT o.ended
		               AND (o.key = '' OR o.key NOT IN (SELECT key FROM target t WHERE t.user_id = u.user_id)))
		       OR EXISTS (SELECT 1 FROM devices d JOIN app a ON a.user_id = d.user_id AND a.key = d.install_id AND NOT a.ended
		                  WHERE d.user_id = u.user_id AND d.install_id <> '' AND `+strayPhoneSQL("u.keyless")+`),
		       ARRAY(SELECT d.id::text FROM devices d
		             WHERE d.user_id = u.user_id AND `+strayPhoneSQL("u.keyless")+`)
		FROM (SELECT user_id, bool_or(key = '') AS keyless FROM target GROUP BY user_id) u`, families)
	if err != nil {
		return nil, nil, err
	}
	var user string
	var others bool
	var phones, sure []string
	if _, err = pgx.ForEachRow(rows, []any{&user, &others, &phones}, func() error {
		switch {
		case len(phones) == 0:
		case len(phones) == 1 && !others:
			sure = append(sure, phones[0])
		default:
			unsure = append(unsure, user)
		}
		return nil
	}); err != nil {
		return nil, nil, err
	}
	suspended, err = collectIDs(tx.Query(ctx, `
		UPDATE devices d SET ingest_key_suspended_at = now()
		WHERE d.id::text = ANY($1) AND d.ingest_key_suspended_at IS NULL AND NOT `+installLiveSQL("d")+`
		RETURNING d.id::text`, sure))
	return suspended, unsure, err
}

// suspendSamePushAddress suspends the user's other rows with the push address of
// a suspended one: older registrations of the same phone, which would
// otherwise still bring it every message. Not a row whose install is signed in:
// then that phone is in use, and the suspended row was its older registration.
func suspendSamePushAddress(ctx context.Context, tx pgx.Tx, devices []string) ([]string, error) {
	return collectIDs(tx.Query(ctx, `
		UPDATE devices o SET ingest_key_suspended_at = now() FROM devices d
		WHERE d.id::text = ANY($1) AND o.ingest_key_suspended_at IS NULL
		  AND `+samePushAddressSQL+` AND NOT `+installLiveSQL("o")+`
		RETURNING o.id::text`, devices))
}

// auditUnidentifiedPhones records that a sign-out may have been incomplete, so that
// somebody can finish it by hand.
func (s *Server) auditUnidentifiedPhones(ctx context.Context, users []string, note string) {
	for _, u := range users {
		s.logAudit(ctx, u, "", "auth.phone_not_identified", note, "")
	}
}

// endFamilies revokes the open tokens of the families and marks the families as
// ended by a person. Families already revoked by the server itself (idle,
// replaced, over the cap) are marked too: their access tokens live on until then
// (see middleware.SessionSignedOut). Returns family -> user of every family this
// call ended or marked, and how many of them were still open.
func endFamilies(ctx context.Context, tx pgx.Tx, families []string, by string) (ended map[string]string, open int, err error) {
	ended = map[string]string{}
	collect := func(rows pgx.Rows, err error) error {
		if err != nil {
			return err
		}
		var fam, user string
		_, err = pgx.ForEachRow(rows, []any{&fam, &user}, func() error { ended[fam] = user; return nil })
		return err
	}
	// Twice: a refresh in flight holds the row lock the first pass waits for,
	// and its new token is only visible to the second.
	for i := 0; i < 2; i++ {
		if err := collect(tx.Query(ctx, `
			UPDATE refresh_sessions SET revoked_at = now(), ended_by = $2
			WHERE family_id = ANY($1) AND revoked_at IS NULL
			RETURNING family_id, user_id::text`, families, by)); err != nil {
			return nil, 0, err
		}
	}
	open = len(ended)
	if err := collect(tx.Query(ctx, `
		UPDATE refresh_sessions SET ended_by = $2
		WHERE family_id = ANY($1) AND ended_by IS NULL
		RETURNING family_id, user_id::text`, families, by)); err != nil {
		return nil, 0, err
	}
	return ended, open, nil
}

// signOutOwnSession is the ordinary sign-out of the calling device: its sign-in
// and its phone's reporting key, nothing else, and no lock. For a phone that
// cannot be told see suspendUnlinkedPhone.
func (s *Server) signOutOwnSession(r *http.Request, userID, family string) (int, error) {
	ctx := r.Context()
	tx, err := s.Pool.Begin(ctx)
	if err != nil {
		return 0, err
	}
	defer tx.Rollback(ctx)
	if err := lockSignIns(ctx, tx, userID); err != nil {
		return 0, err
	}
	_, open, err := endFamilies(ctx, tx, []string{family}, endedByLogout)
	if err != nil {
		return 0, err
	}
	const mine = `(d.id::text = $2 OR (d.install_id <> '' AND d.install_id = (
		SELECT max(client_key) FROM refresh_sessions WHERE family_id = $3 AND user_id = $1)))`
	device := middleware.DeviceIDHeader(r)
	// The key goes, and the row stays suspended so that the phone gets no pushes
	// until somebody signs in on it again.
	devices, err := collectIDs(tx.Query(ctx, `
		UPDATE devices d SET ingest_key_hash = NULL, ingest_key_expires_at = NULL,
		       ingest_key_suspended_at = COALESCE(d.ingest_key_suspended_at, now())
		WHERE d.user_id = $1 AND `+mine+`
		RETURNING d.id::text`, userID, device, family))
	if err != nil {
		return 0, err
	}
	var unsure []string
	if len(devices) == 0 {
		if devices, unsure, err = suspendUnlinkedPhone(ctx, tx, []string{family}); err != nil {
			return 0, err
		}
	}
	twins, err := suspendSamePushAddress(ctx, tx, devices)
	if err != nil {
		return 0, err
	}
	devices = append(devices, twins...)
	if err := tx.Commit(ctx); err != nil {
		return 0, err
	}
	s.dropSessionSockets(userID, family)
	s.auditUnidentifiedPhones(ctx, unsure, noteDeviceUnknown)
	for _, d := range devices {
		s.Direct.CloseDevice(d)
	}
	return open, nil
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
	if err := lockSignIns(ctx, tx, userID); err != nil {
		return err
	}
	for i := 0; i < 2; i++ { // twice: see endFamilies
		if _, err := tx.Exec(ctx, `
			UPDATE refresh_sessions SET revoked_at = COALESCE(revoked_at, now()), ended_by = $2
			WHERE user_id = $1 AND (revoked_at IS NULL OR ended_by IS NULL)`, userID, endedByAll); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(ctx, `
		UPDATE devices SET ingest_key_suspended_at = now()
		WHERE user_id = $1 AND ingest_key_suspended_at IS NULL`, userID); err != nil {
		return err
	}
	if _, err := tx.Exec(ctx, `
		INSERT INTO sign_in_locks (user_id, install_id)
		SELECT $1::uuid, k FROM (
		  SELECT client_key AS k FROM refresh_sessions WHERE user_id = $1 AND client_key IS NOT NULL
		  UNION SELECT install_id FROM devices WHERE user_id = $1) i
		WHERE k <> '' AND k <> $2
		ON CONFLICT (user_id, install_id) DO NOTHING`, userID, ownInstall); err != nil {
		return err
	}
	if err := tx.Commit(ctx); err != nil {
		return err
	}
	s.Direct.CloseUser(userID)
	return nil
}

// deletedDevice is what signing out the phone of a deleted device needs to know.
type deletedDevice struct {
	install   string
	active    bool // see activePhoneSQL
	live      bool // its install has a live sign-in
	isBrowser bool
}

// signOutDeletedDevice ends the sign-ins of the app install a deleted device
// belonged to, unless that is the caller's own. The caller holds lockSignIns.
func signOutDeletedDevice(ctx context.Context, tx pgx.Tx, userID string, d deletedDevice, ownSession, ownInstall string) (signOutResult, error) {
	var res signOutResult
	if d.install == "" {
		if d.isBrowser {
			return res, nil
		}
		return signOutUnlinkedDevice(ctx, tx, userID, d, d.active, ownSession, ownInstall)
	}
	if d.install == ownInstall {
		return res, nil
	}
	fams, err := collectIDs(tx.Query(ctx, `
		SELECT DISTINCT family_id FROM refresh_sessions
		WHERE user_id = $1 AND client_key = $2 AND (revoked_at IS NULL OR ended_by IS NULL)`, userID, d.install))
	if err != nil || slices.Contains(fams, ownSession) {
		return res, err
	}
	if len(fams) > 0 {
		if res, err = signOutFamilies(ctx, tx, fams, endedByUser); err != nil {
			return res, err
		}
	}
	// Also when no sign-in is open any more (swept as idle): the phone may still
	// hold the password.
	if err := lockInstall(ctx, tx, userID, d.install); err != nil || d.live || !d.active {
		return res, err
	}
	// The phone may be signed in with a sign-in that does not name its install.
	// When it also had one that does (closed by the server), that is not certain.
	more, err := signOutUnlinkedDevice(ctx, tx, userID, d, len(fams) == 0, ownSession, ownInstall)
	if len(fams) == 0 || err != nil {
		return more, err
	}
	if len(more.unsure) > 0 {
		res.unsure, res.note = more.unsure, more.note
	}
	return res, nil
}

// lockInstall refuses sign-ins with a saved password from an app install.
func lockInstall(ctx context.Context, tx pgx.Tx, userID, install string) error {
	_, err := tx.Exec(ctx, `
		INSERT INTO sign_in_locks (user_id, install_id) VALUES ($1, $2)
		ON CONFLICT (user_id, install_id) DO NOTHING`, userID, install)
	return err
}

// signOutUnlinkedDevice is suspendUnlinkedPhone the other way round: the deleted
// device is not linked to any install, or no live sign-in names its install (then
// only sign-ins that name none are looked at), and the sign-in is looked for. It is
// ended only when certain is true and nothing else fits: the device was the user's
// only such phone, and one app install only is signed in without a device. When that
// is the caller's own, nothing is ended. Several possible sign-ins, or phones: the
// user is returned in unsure.
func signOutUnlinkedDevice(ctx context.Context, tx pgx.Tx, userID string, d deletedDevice, certain bool, ownSession, ownInstall string) (signOutResult, error) {
	var res signOutResult
	rows, err := tx.Query(ctx, `WITH `+looseSignInsSQL(`$1::uuid`)+`
		SELECT family_id, key FROM loose WHERE NOT ended AND ($2 = '' OR key = '')`, userID, d.install)
	if err != nil {
		return res, err
	}
	var fams []string
	installs := map[string]bool{}
	own, keyless := false, false
	var fam, key string
	if _, err := pgx.ForEachRow(rows, []any{&fam, &key}, func() error {
		fams = append(fams, fam)
		own = own || fam == ownSession || (key != "" && key == ownInstall)
		if key == "" {
			keyless = true
			key = "family " + fam // cannot be told from others: counts by itself
		}
		installs[key] = true
		return nil
	}); err != nil {
		return res, err
	}
	if len(installs) == 0 || (len(installs) == 1 && own) {
		return res, nil
	}
	var others bool
	if err := tx.QueryRow(ctx, `
		SELECT EXISTS (SELECT 1 FROM devices d WHERE d.user_id = $1 AND `+strayPhoneSQL("$2::bool")+`)`, userID, keyless).Scan(&others); err != nil {
		return res, err
	}
	// Without a session id the caller could be the one sign-in found.
	if len(installs) > 1 || others || !certain || ownSession == "" {
		res.unsure, res.note = []string{userID}, noteSignInUnknown
		return res, nil
	}
	return signOutFamilies(ctx, tx, fams, endedByUser)
}

// savedPasswordRefused decides whether a sign-in with the right password must be
// refused because the install is locked and nobody typed that password. mode is
// the app's own statement ("typed", "silent", or "" from older apps). The answer
// holds as long as the caller's transaction keeps lockSignIns.
//
// An app up to 0.26.50 does not say, and nothing else tells: when the refusal got
// lost on the way it tries the saved password again, at any later time. A locked
// one is therefore refused until it is updated (or the password is changed, see
// cutOffPhones).
func savedPasswordRefused(ctx context.Context, tx pgx.Tx, userID, install, mode string) (bool, error) {
	var refused bool
	switch {
	case mode == signInTyped:
		return false, nil
	case mode == signInSilent:
		// Also refused: an install the server has never seen while some phone of
		// this user is locked. An iPhone keeps the saved password when the app is
		// removed and installed again, but gets a new install id.
		err := tx.QueryRow(ctx, `
			SELECT EXISTS (SELECT 1 FROM sign_in_locks WHERE user_id = $1 AND install_id = $2)
			    OR (EXISTS (SELECT 1 FROM sign_in_locks WHERE user_id = $1)
			        AND NOT EXISTS (SELECT 1 FROM refresh_sessions WHERE user_id = $1 AND client_key = $2)
			        AND NOT EXISTS (SELECT 1 FROM devices WHERE user_id = $1 AND install_id = $2 AND install_id <> ''))`,
			userID, install).Scan(&refused)
		return refused, err
	}
	// No install: a browser, or an app too old to name it.
	err := tx.QueryRow(ctx, `
		SELECT EXISTS (SELECT 1 FROM sign_in_locks WHERE user_id = $1 AND install_id = $2)`, userID, install).Scan(&refused)
	return refused, err
}

// refuseRefresh answers a refresh with a dead token. When a person ended that
// sign-in, the install presenting it is locked and its device suspended: this
// catches a phone whose install id was not known when it was signed out. The code tells newer apps to delete the
// saved password. Skipped once the install has a newer live sign-in, so a stale
// token turning up later cannot disturb it.
// When nobody ended it (idle, expired) the install is remembered instead.
func (s *Server) refuseRefresh(w http.ResponseWriter, r *http.Request, userID, jti string) {
	body := map[string]string{"error": "invalid refresh token"}
	if s.Pool != nil && jti != "" {
		install := installIDHeader(r)
		var signedOut bool
		var suspended []string
		// Under the lock: a sign-in on this install between the look and the new
		// lock would otherwise be locked although it is live.
		err := s.withSignInLock(r.Context(), userID, func(tx pgx.Tx) error {
			if err := tx.QueryRow(r.Context(), `
				SELECT EXISTS (SELECT 1 FROM refresh_sessions
				               WHERE jti = $1 AND user_id = $2 AND ended_by IN ('user', 'admin', 'logout_all'))
				   AND NOT EXISTS (SELECT 1 FROM refresh_sessions
				                   WHERE user_id = $2 AND client_key = $3 AND used_at IS NULL AND revoked_at IS NULL AND expires_at > now())`,
				jti, userID, install).Scan(&signedOut); err != nil || !signedOut || install == "" {
				return err
			}
			if err := lockInstall(r.Context(), tx, userID, install); err != nil {
				return err
			}
			var err error
			if suspended, err = collectIDs(tx.Query(r.Context(), `
				UPDATE devices SET ingest_key_suspended_at = now()
				WHERE user_id = $1 AND install_id = $2 AND ingest_key_suspended_at IS NULL
				RETURNING id::text`, userID, install)); err != nil {
				return err
			}
			twins, err := suspendSamePushAddress(r.Context(), tx, suspended)
			suspended = append(suspended, twins...)
			return err
		})
		if err != nil {
			// Not a verdict the app may act on by signing in again: let it retry.
			writeError(w, http.StatusServiceUnavailable, "temporarily unavailable")
			return
		}
		for _, d := range suspended {
			s.Direct.CloseDevice(d)
		}
		if !signedOut && install != "" {
			s.rememberInstall(r.Context(), userID, jti, install)
		}
		if signedOut {
			body["code"] = codeSignedOut
		}
	}
	writeJSON(w, http.StatusUnauthorized, body)
}

// rememberInstall notes the install that presented a genuine refresh token of a
// sign-in nobody ended, so that savedPasswordRefused does not take a phone unused
// for weeks for an unknown one while some other phone is locked. The row may be
// purged already; the marks of signed-out phones are kept (see Purge), so no row
// means nobody ended it. Best effort: at worst the password must be typed.
func (s *Server) rememberInstall(ctx context.Context, userID, jti, install string) {
	_, _ = s.Pool.Exec(ctx, `
		INSERT INTO refresh_sessions (jti, family_id, user_id, expires_at, revoked_at, client_key)
		VALUES ($1, $1, $2, now(), now(), $3)
		ON CONFLICT (jti) DO UPDATE SET client_key = EXCLUDED.client_key
		WHERE refresh_sessions.user_id = EXCLUDED.user_id AND refresh_sessions.client_key IS NULL
		  AND refresh_sessions.ended_by IS NULL`, jti, userID, install)
}
