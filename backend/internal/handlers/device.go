package handlers

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"
	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/TheTractorHacker/openfamily/backend/internal/push"
)

// RegisterDevice registers a new device for the authenticated user.
func (s *Server) RegisterDevice(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}

	if !s.allowKey(w, "devcreate:user:"+claims.UserID, deviceCreatePerUser, deviceCreateWindow) {
		return
	}

	var req struct {
		Platform            string `json:"platform"`
		Name                string `json:"name"`
		PushToken           string `json:"push_token,omitempty"`
		UnifiedPushEndpoint string `json:"unifiedpush_endpoint,omitempty"`
		PushTransport       string `json:"push_transport,omitempty"`
		AppVersion          string `json:"app_version,omitempty"`
		InstallID           string `json:"install_id,omitempty"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	req.InstallID = strings.TrimSpace(req.InstallID)
	if !validInstallID(req.InstallID) {
		writeError(w, http.StatusBadRequest, "invalid install_id")
		return
	}
	// The sign-in is tied to the install in the header; a device tied to another
	// one would escape its sign-out. Apps send the same id in both places, older
	// ones only in the body.
	if h := installIDHeader(r); h != "" {
		req.InstallID = h
	}
	if req.Platform != "ios" && req.Platform != "android" && req.Platform != "web" {
		writeError(w, http.StatusBadRequest, "platform must be ios, android, or web")
		return
	}
	if msg := validateDevicePushFields(req.Platform, req.PushToken, req.UnifiedPushEndpoint); msg != "" {
		writeError(w, http.StatusBadRequest, msg)
		return
	}
	if msg := s.validatePushTransport(req.Platform, req.PushTransport); msg != "" {
		writeError(w, http.StatusBadRequest, msg)
		return
	}

	// Issue a fresh ingest key for the background reporter. Only the SHA-256
	// hash is stored; the plaintext key is returned exactly once, here.
	ingestKey, err := middleware.GenerateDeviceIngestKey()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to generate device key")
		return
	}

	var device struct {
		ID         string `json:"id"`
		UserID     string `json:"user_id"`
		Platform   string `json:"platform"`
		Name       string `json:"name"`
		AppVersion string `json:"app_version"`
	}
	keyHash := middleware.EncodeIngestKeyHash(middleware.HashDeviceIngestKey(ingestKey))

	tx, ok := s.beginWithLiveSession(w, r, claims)
	if !ok {
		return
	}
	defer tx.Rollback(r.Context())

	// Reuse the caller's existing row for the same install (install_id) or
	// the same push registration (token / UnifiedPush endpoint) instead of
	// stacking a new device on every login or reinstall. A reused row gets a
	// fresh ingest key (the plaintext is only ever returned here) and comes
	// back out of "hidden".
	var existingID string
	err = tx.QueryRow(r.Context(), `
		SELECT id::text FROM devices
		WHERE user_id = $1 AND platform = $2
		  AND (($3 <> '' AND install_id = $3)
		    OR ($4 <> '' AND push_token = $4)
		    OR ($5 <> '' AND unifiedpush_endpoint = $5))
		ORDER BY (install_id = $3 AND $3 <> '') DESC, last_seen DESC NULLS LAST, created_at DESC
		LIMIT 1`,
		claims.UserID, req.Platform, req.InstallID, req.PushToken, req.UnifiedPushEndpoint).Scan(&existingID)
	if err != nil && !errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusInternalServerError, "failed to register device")
		return
	}
	status := http.StatusCreated
	if existingID != "" {
		status = http.StatusOK
		err = tx.QueryRow(r.Context(), `
			UPDATE devices SET
			  name = COALESCE(NULLIF($3, ''), name),
			  push_token = COALESCE(NULLIF($4, ''), push_token),
			  unifiedpush_endpoint = COALESCE(NULLIF($5, ''), unifiedpush_endpoint),
			  push_transport = CASE WHEN $6 <> '' THEN $6 ELSE push_transport END,
			  app_version = COALESCE(NULLIF($7, ''), app_version),
			  install_id = CASE WHEN $8 <> '' THEN $8 ELSE install_id END,
			  ingest_key_hash = $9, ingest_key_expires_at = $10, ingest_key_suspended_at = NULL,
			  hidden_at = NULL, last_seen = now()
			WHERE id = $1 AND user_id = $2
			RETURNING id, user_id, platform, COALESCE(name,''), COALESCE(app_version,'')`,
			existingID, claims.UserID, req.Name, req.PushToken, req.UnifiedPushEndpoint, req.PushTransport,
			req.AppVersion, req.InstallID, keyHash, newIngestKeyExpiry(),
		).Scan(&device.ID, &device.UserID, &device.Platform, &device.Name, &device.AppVersion)
	} else {
		err = tx.QueryRow(r.Context(), `
			INSERT INTO devices (user_id, platform, name, push_token, unifiedpush_endpoint, app_version, ingest_key_hash, ingest_key_expires_at, push_transport, install_id)
			VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
			RETURNING id, user_id, platform, name, app_version`,
			claims.UserID, req.Platform, req.Name, req.PushToken, req.UnifiedPushEndpoint, req.AppVersion,
			keyHash, newIngestKeyExpiry(), req.PushTransport, req.InstallID,
		).Scan(&device.ID, &device.UserID, &device.Platform, &device.Name, &device.AppVersion)
	}
	if err == nil {
		err = tx.Commit(r.Context())
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to register device")
		return
	}
	writeJSON(w, status, struct {
		ID         string `json:"id"`
		UserID     string `json:"user_id"`
		Platform   string `json:"platform"`
		Name       string `json:"name"`
		AppVersion string `json:"app_version"`
		IngestKey  string `json:"ingest_key"`
	}{device.ID, device.UserID, device.Platform, device.Name, device.AppVersion, ingestKey})
}

// beginWithLiveSession starts a transaction for issuing a reporting key. The
// caller's sign-in must still be open: its tokens are locked until the
// transaction ends, so a revocation either waits and then finds (and suspends)
// the new key, or is seen here and the request is refused. Without this, a request
// that was authenticated just before a sign-out would undo the suspension. A
// token that names no sign-in passes unchecked. On false the answer is written.
func (s *Server) beginWithLiveSession(w http.ResponseWriter, r *http.Request, claims *auth.Claims) (pgx.Tx, bool) {
	tx, err := s.Pool.Begin(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue device key")
		return nil, false
	}
	if claims.SessionID == "" {
		return tx, true
	}
	// Spent tokens count as well: a refresh running at the same time replaces
	// the unspent one, and its successor is not visible to this statement.
	tag, err := tx.Exec(r.Context(), `
		SELECT 1 FROM refresh_sessions
		WHERE family_id = $1 AND user_id = $2 AND revoked_at IS NULL FOR SHARE`, claims.SessionID, claims.UserID)
	if err == nil && tag.RowsAffected() > 0 {
		return tx, true
	}
	_ = tx.Rollback(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to issue device key")
	} else {
		writeError(w, http.StatusUnauthorized, "invalid or expired token")
	}
	return nil, false
}

// RotateDeviceIngestKey issues a fresh ingest key for an existing device
// (`POST /devices/{id}/ingest-key`), invalidating the previous one.
//
// This is how installs that registered before ingest keys existed (their
// devices.ingest_key_hash is NULL) obtain one, and how a suspected-leaked key
// is replaced. The plaintext key is returned exactly once; only its hash is
// stored.
func (s *Server) RotateDeviceIngestKey(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	id := chi.URLParam(r, "id")
	if !knownIDShape(w, id, "device") {
		return
	}
	if id == "" {
		writeError(w, http.StatusBadRequest, "device id required")
		return
	}

	ingestKey, err := middleware.GenerateDeviceIngestKey()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to generate device key")
		return
	}
	tx, ok := s.beginWithLiveSession(w, r, claims)
	if !ok {
		return
	}
	defer tx.Rollback(r.Context())
	tag, err := tx.Exec(r.Context(), `
		UPDATE devices SET ingest_key_hash = $1, ingest_key_expires_at = $4, ingest_key_suspended_at = NULL WHERE id = $2 AND user_id = $3`,
		middleware.EncodeIngestKeyHash(middleware.HashDeviceIngestKey(ingestKey)), id, claims.UserID, newIngestKeyExpiry())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to rotate device key")
		return
	}
	if tag.RowsAffected() == 0 {
		writeError(w, http.StatusNotFound, "device not found")
		return
	}
	if err := tx.Commit(r.Context()); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to rotate device key")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"ingest_key": ingestKey})
}

// DeleteDevice removes one of the caller's devices (`DELETE /devices/{id}`).
// Deleting the row revokes its ingest key immediately and, via ON DELETE
// CASCADE, also removes the device's stored location history and push-tracking
// rows. Only the owner can delete; another user's device id is a 404. The app
// install the device belonged to is signed out as well (it would otherwise just
// register again), unless it is the caller's own. See signOutUnlinkedDevice for a
// device not linked to any install.
func (s *Server) DeleteDevice(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	id := chi.URLParam(r, "id")
	if !knownIDShape(w, id, "device") {
		return
	}
	if id == "" {
		writeError(w, http.StatusBadRequest, "device id required")
		return
	}
	var res signOutResult
	err := s.withSignInLock(r.Context(), claims.UserID, func(tx pgx.Tx) error {
		var d deletedDevice
		err := tx.QueryRow(r.Context(), `
			DELETE FROM devices d WHERE d.id = $1 AND d.user_id = $2
			RETURNING d.install_id, `+activePhoneSQL+`, `+installLiveSQL("d")+`, d.platform = 'web'`, id, claims.UserID).Scan(&d.install, &d.active, &d.live, &d.isBrowser)
		if err != nil || strings.EqualFold(id, middleware.DeviceIDHeader(r)) {
			return err // the caller's own device: no sign-in is ended
		}
		res, err = signOutDeletedDevice(r.Context(), tx, claims.UserID, d, claims.SessionID, installIDHeader(r))
		return err
	})
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusNotFound, "device not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to delete device")
		return
	}
	s.finishSignOut(r.Context(), res)
	s.Direct.CloseDevice(id)
	s.logAudit(r.Context(), claims.UserID, "", "device.deleted", "deleted device "+id, clientIP(r))
	w.WriteHeader(http.StatusNoContent)
}

// UpdateDevice attaches or clears push credentials on an existing device.
// Empty strings clear the corresponding column; omitted fields are left as-is.
func (s *Server) UpdateDevice(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	id := chi.URLParam(r, "id")
	if !knownIDShape(w, id, "device") {
		return
	}
	if id == "" {
		writeError(w, http.StatusBadRequest, "device id required")
		return
	}

	var req struct {
		PushToken           *string `json:"push_token"`
		UnifiedPushEndpoint *string `json:"unifiedpush_endpoint"`
		PushTransport       *string `json:"push_transport"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	if req.PushToken == nil && req.UnifiedPushEndpoint == nil && req.PushTransport == nil {
		writeError(w, http.StatusBadRequest, "provide push_token, unifiedpush_endpoint or push_transport")
		return
	}

	var platform string
	var curToken, curEndpoint *string
	var transport string
	err := s.Pool.QueryRow(r.Context(), `
		SELECT platform, push_token, unifiedpush_endpoint, push_transport
		FROM devices WHERE id = $1 AND user_id = $2`, id, claims.UserID,
	).Scan(&platform, &curToken, &curEndpoint, &transport)
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusNotFound, "device not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load device")
		return
	}

	token := derefOrEmpty(curToken)
	endpoint := derefOrEmpty(curEndpoint)
	if req.PushToken != nil {
		token = strings.TrimSpace(*req.PushToken)
	}
	if req.UnifiedPushEndpoint != nil {
		endpoint = strings.TrimSpace(*req.UnifiedPushEndpoint)
	}
	if req.PushTransport != nil {
		transport = strings.TrimSpace(*req.PushTransport)
	}
	if msg := validateDevicePushFields(platform, token, endpoint); msg != "" {
		writeError(w, http.StatusBadRequest, msg)
		return
	}
	if req.PushTransport != nil {
		if msg := s.validatePushTransport(platform, transport); msg != "" {
			writeError(w, http.StatusBadRequest, msg)
			return
		}
	}

	_, err = s.Pool.Exec(r.Context(), `
		UPDATE devices SET push_token = NULLIF($1, ''), unifiedpush_endpoint = NULLIF($2, ''), push_transport = $5
		WHERE id = $3 AND user_id = $4`,
		token, endpoint, id, claims.UserID, transport)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update device")
		return
	}
	writeJSON(w, http.StatusOK, map[string]string{"id": id})
}

// ListDevices returns the authenticated user's devices.
func (s *Server) ListDevices(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}

	rows, err := s.Pool.Query(r.Context(), `
		SELECT id, user_id, platform, name, last_seen, app_version, created_at
		FROM devices WHERE user_id = $1 ORDER BY created_at`, claims.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to list devices")
		return
	}
	defer rows.Close()

	type deviceOut struct {
		ID         string     `json:"id"`
		UserID     string     `json:"user_id"`
		Platform   string     `json:"platform"`
		Name       string     `json:"name"`
		LastSeen   *time.Time `json:"last_seen,omitempty"`
		AppVersion string     `json:"app_version"`
		CreatedAt  time.Time  `json:"created_at"`
	}
	devices := []deviceOut{}
	for rows.Next() {
		var d deviceOut
		if err := rows.Scan(&d.ID, &d.UserID, &d.Platform, &d.Name, &d.LastSeen, &d.AppVersion, &d.CreatedAt); err != nil {
			writeError(w, http.StatusInternalServerError, "failed to scan device")
			return
		}
		devices = append(devices, d)
	}
	writeJSON(w, http.StatusOK, devices)
}

// HeartbeatDevice records that an authenticated device is alive without
// reporting a location: `POST /devices/heartbeat` with {"device_id": ...}.
//
// Clients send this while stationary so the family sees fresh "last seen"
// freshness without growing the locations table (the ingest path separately
// dedups stationary points; the heartbeat covers clients whose GPS stream does
// not fire at all when not moving). It only touches devices.last_seen and
// broadcasts a `presence` frame — no location rows are written.
func (s *Server) HeartbeatDevice(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}

	if !s.allowKey(w, "heartbeat:user:"+claims.UserID, heartbeatPerUser, heartbeatWindow) {
		return
	}

	var req struct {
		DeviceID   string   `json:"device_id"`
		BatteryPct *float64 `json:"battery_pct,omitempty"`
		Charging   *bool    `json:"charging,omitempty"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	if req.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_id is required")
		return
	}
	if !knownIDShape(w, req.DeviceID, "device") {
		return
	}

	var ownerID string
	err := s.Pool.QueryRow(r.Context(), `
		SELECT user_id FROM devices WHERE id = $1`, req.DeviceID).Scan(&ownerID)
	if errors.Is(err, pgx.ErrNoRows) {
		writeError(w, http.StatusNotFound, "device not found")
		return
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load device")
		return
	}
	if ownerID != claims.UserID {
		writeError(w, http.StatusForbidden, "device does not belong to you")
		return
	}

	if _, err := s.Pool.Exec(r.Context(), `
		UPDATE devices SET last_seen = now() WHERE id = $1 AND user_id = $2`,
		req.DeviceID, claims.UserID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to update device")
		return
	}

	s.noteReport(r.Context(), claims.UserID, time.Now())

	// Best-effort liveness fan-out: family members see the member stay fresh
	// without any position change.
	go s.broadcastPresence(claims.UserID, time.Now(), req.BatteryPct, req.Charging)

	w.WriteHeader(http.StatusNoContent)
}

// validateDevicePushFields returns a client-facing error or "" if the
// platform/credential combination is acceptable. Empty credentials are
// allowed (the device simply will not receive pushes).
func validateDevicePushFields(platform, pushToken, unifiedpushEndpoint string) string {
	if platform == "ios" && unifiedpushEndpoint != "" {
		return "ios devices must use push_token, not unifiedpush_endpoint"
	}
	if platform == "android" && pushToken != "" {
		return "android devices must use unifiedpush_endpoint, not push_token"
	}
	if unifiedpushEndpoint != "" {
		if err := push.ValidateUnifiedPushEndpoint(unifiedpushEndpoint); err != nil {
			return "invalid unifiedpush_endpoint"
		}
	}
	return ""
}

func derefOrEmpty(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}

// validInstallID accepts an empty id (older apps) or a well-formed one.
func validInstallID(v string) bool { return v == "" || middleware.ValidInstallID(v) }
