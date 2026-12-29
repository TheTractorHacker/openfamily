package handlers

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"html"
	"log/slog"
	"math"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"github.com/go-chi/chi/v5"
	"github.com/jackc/pgx/v5"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
)

const (
	alertCheckIn      = "check_in"
	alertHelp         = "help"
	alertSOS          = "sos"
	alertStatusActive = "active"
	maxAlertNote      = 280
)

type alertRow struct {
	ID         string
	UserID     string
	FamilyID   string
	Type       string
	Status     string
	Lat        *float64
	Lon        *float64
	Note       string
	ShareToken string
	CreatedAt  time.Time
	SenderName string

	ShareExpiresAt *time.Time
	ShareRevokedAt *time.Time
}

type alertJSON struct {
	ID        string    `json:"id"`
	Type      string    `json:"type"`
	Status    string    `json:"status"`
	Lat       *float64  `json:"lat,omitempty"`
	Lon       *float64  `json:"lon,omitempty"`
	Note      string    `json:"note,omitempty"`
	CreatedAt time.Time `json:"created_at"`
	Message   string    `json:"message,omitempty"`
	// PositionWithheld is true when the circle is end-to-end encrypted and the
	// server therefore stored no position; the phone sends it sealed.
	PositionWithheld bool `json:"position_withheld,omitempty"`
	// Recipients is how many people can be told (alert_audience.go); 0 means
	// nobody. Absent when it is not known. Only the sender ever gets it.
	Recipients *int `json:"recipients,omitempty"`
}

// PostCheckIn records a family check-in and fans it out (WS, push, SMS).
func (s *Server) PostCheckIn(w http.ResponseWriter, r *http.Request) {
	s.postAlert(w, r, alertCheckIn, false)
}

// PostHelp records a non-emergency help alert. Family only (no emergency contacts).
func (s *Server) PostHelp(w http.ResponseWriter, r *http.Request) {
	s.postAlert(w, r, alertHelp, false)
}

// PostSOS records an emergency SOS. Family plus the sender's emergency contacts.
func (s *Server) PostSOS(w http.ResponseWriter, r *http.Request) {
	s.postAlert(w, r, alertSOS, true)
}

func (s *Server) loadOwnAlert(w http.ResponseWriter, r *http.Request, userID string) (alertRow, bool) {
	id := chi.URLParam(r, "id")
	if id == "" {
		writeError(w, http.StatusBadRequest, "alert id required")
		return alertRow{}, false
	}
	var a alertRow
	err := s.Pool.QueryRow(r.Context(), `
		SELECT a.id, a.user_id, COALESCE(a.family_id::text, ''), a.type, a.status, a.lat, a.lon, COALESCE(a.note, ''),
		       a.share_token, a.created_at, u.name
		FROM alerts a JOIN users u ON u.id = a.user_id
		WHERE a.id = $1 AND a.user_id = $2`, id, userID,
	).Scan(&a.ID, &a.UserID, &a.FamilyID, &a.Type, &a.Status, &a.Lat, &a.Lon, &a.Note, &a.ShareToken, &a.CreatedAt, &a.SenderName)
	if err != nil {
		writeError(w, http.StatusNotFound, "alert not found")
		return alertRow{}, false
	}
	return a, true
}

// ResolveAlert marks the caller's alert resolved and sends an "I'm safe" follow-up.
func (s *Server) ResolveAlert(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	a, ok := s.loadOwnAlert(w, r, claims.UserID)
	if !ok {
		return
	}
	if a.Status != alertStatusActive {
		writeJSON(w, http.StatusOK, alertJSON{ID: a.ID, Type: a.Type, Status: a.Status, Lat: a.Lat, Lon: a.Lon, Note: a.Note, CreatedAt: a.CreatedAt})
		return
	}
	if _, err := s.Pool.Exec(r.Context(), `
		UPDATE alerts SET status = 'resolved', resolved_at = now() WHERE id = $1 AND user_id = $2`,
		a.ID, claims.UserID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to resolve alert")
		return
	}
	a.Status = "resolved"
	go s.fanOutResolved(a)
	writeJSON(w, http.StatusOK, alertJSON{ID: a.ID, Type: a.Type, Status: a.Status, Lat: a.Lat, Lon: a.Lon, Note: a.Note, CreatedAt: a.CreatedAt})
}

// validAlertCoord accepts an absent value or a finite one within [min, max].
func validAlertCoord(v *float64, min, max float64) bool {
	if v == nil {
		return true
	}
	return !math.IsNaN(*v) && !math.IsInf(*v, 0) && *v >= min && *v <= max
}

type alertRequest struct {
	Note string   `json:"note"`
	Lat  *float64 `json:"lat"`
	Lon  *float64 `json:"lon"`
	// ClientID is chosen by the phone and makes a replay of a queued request
	// idempotent (docs/design/OFFLINE_RESILIENCE.md). Optional.
	ClientID string `json:"client_id"`
}

// decodeAlertRequest parses and validates an alert body: note length, and
// client-supplied coordinates must be finite and in range (BSEC-010). It
// returns a client-facing message, or "" when the request is acceptable.
func decodeAlertRequest(r *http.Request) (req alertRequest, note, errMsg string) {
	if r.Body != nil && r.ContentLength != 0 {
		if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
			return req, "", "invalid request body"
		}
	}
	// The database cannot store a NUL; drop it rather than refuse the alert.
	note = strings.TrimSpace(strings.ReplaceAll(req.Note, "\x00", ""))
	if utf8.RuneCountInString(note) > maxAlertNote {
		return req, "", "note is too long"
	}
	if !validAlertCoord(req.Lat, -90, 90) || !validAlertCoord(req.Lon, -180, 180) {
		return req, "", "lat/lon out of range"
	}
	return req, note, ""
}

// priorAlert returns the caller's alert stored under clientID, if any.
func (s *Server) priorAlert(r *http.Request, userID, clientID string) (alertJSON, bool) {
	var a alertRow
	err := s.Pool.QueryRow(r.Context(), `
		SELECT id, user_id, COALESCE(family_id::text, ''), type, status, lat, lon, COALESCE(note, ''), created_at
		FROM alerts WHERE user_id = $1 AND client_id = $2`, userID, clientID,
	).Scan(&a.ID, &a.UserID, &a.FamilyID, &a.Type, &a.Status, &a.Lat, &a.Lon, &a.Note, &a.CreatedAt)
	if err != nil {
		return alertJSON{}, false
	}
	recipients, message := s.alertAudience(r.Context(), a)
	return alertJSON{ID: a.ID, Type: a.Type, Status: a.Status, Lat: a.Lat, Lon: a.Lon, Note: a.Note, CreatedAt: a.CreatedAt,
		Message: message, Recipients: recipients}, true
}

func (s *Server) postAlert(w http.ResponseWriter, r *http.Request, typ string, includeContacts bool) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	familyID, err := s.familyIDForUser(r.Context(), claims.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load family")
		return
	}
	// A user in app-made circles only has no family: the alert goes to their
	// live circles instead (alert_circles.go).
	circlesOut, err := s.senderAlertCircles(r.Context(), claims.UserID, familyID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load circles")
		return
	}
	if len(circlesOut) == 0 {
		writeE2EECode(w, http.StatusConflict, "no_circle", "You are not in a circle, so there is nobody to tell.")
		return
	}
	req, note, errMsg := decodeAlertRequest(r)
	if errMsg != "" {
		writeError(w, http.StatusBadRequest, errMsg)
		return
	}
	if !validClientID(req.ClientID) {
		writeError(w, http.StatusBadRequest, "invalid client_id")
		return
	}
	// A replay of a request the server already stored (the first answer was lost
	// on a bad connection) returns that alert: no second fan-out, no second
	// push or SMS, and it does not count against the cooldown.
	if req.ClientID != "" {
		if prior, ok := s.priorAlert(r, claims.UserID, req.ClientID); ok {
			writeJSON(w, http.StatusOK, prior)
			return
		}
	}
	cfg := s.alertLimits()
	window := cfg.CheckInCooldown
	if typ == alertSOS {
		window = cfg.SOSCooldown
	}
	if s.AlertLimit != nil && !s.AlertLimit.Allow("alert:"+typ+":"+claims.UserID, 1, window) {
		if typ == alertSOS {
			writeError(w, http.StatusTooManyRequests,
				"you already sent an SOS a moment ago; wait a couple of minutes before sending another")
			return
		}
		writeError(w, http.StatusTooManyRequests, "too many requests")
		return
	}
	// Family-wide ceiling for check-in/help. SOS is never blocked by it: the
	// family push/WebSocket fan-out always happens, only SMS is capped.
	if typ != alertSOS && cfg.FamilyMaxPerHour > 0 && familyID != "" {
		var n int
		if err := s.Pool.QueryRow(r.Context(), `
			SELECT count(*) FROM alerts
			WHERE family_id = $1 AND type IN ('check_in', 'help') AND created_at > now() - interval '1 hour'`,
			familyID).Scan(&n); err == nil && n >= cfg.FamilyMaxPerHour {
			writeError(w, http.StatusTooManyRequests, "your family has sent too many check-ins or help requests in the last hour")
			return
		}
	}

	lat, lon := req.Lat, req.Lon
	// A private (end-to-end encrypted) circle never gets a plaintext position:
	// the alert still goes out (SOS must not fail), without coordinates; the
	// phone sends the position as a sealed "checkin" item. The server keeps a
	// position only when at least one recipient circle may hold it, and shows
	// it only through such circles (alertCoordsVisibleSQL, broadcastAlert).
	storePosition := len(circleIDsWhere(circlesOut, true)) > 0
	positionWithheld := len(circleIDsWhere(circlesOut, false)) > 0
	if !storePosition {
		lat, lon = nil, nil
	}
	if storePosition && (lat == nil || lon == nil) {
		var lastLat, lastLon float64
		err := s.Pool.QueryRow(r.Context(),
			`SELECT lat, lon FROM member_positions WHERE user_id = $1`, claims.UserID,
		).Scan(&lastLat, &lastLon)
		if err != nil && err != pgx.ErrNoRows {
			writeError(w, http.StatusInternalServerError, "failed to load location")
			return
		}
		if err == nil {
			lat, lon = &lastLat, &lastLon
		}
	}

	token, err := newShareToken()
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create alert")
		return
	}

	var a alertRow
	err = s.Pool.QueryRow(r.Context(), `
		INSERT INTO alerts (user_id, family_id, type, status, lat, lon, note, share_token, share_expires_at, client_id)
		VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, NULLIF($10, ''))
		ON CONFLICT (user_id, client_id) WHERE client_id IS NOT NULL DO NOTHING
		RETURNING id, user_id, COALESCE(family_id::text, ''), type, status, lat, lon, note, share_token, created_at`,
		claims.UserID, nullIfEmpty(familyID), typ, alertStatusActive, lat, lon, note, token, time.Now().Add(cfg.ShareTTL), req.ClientID,
	).Scan(&a.ID, &a.UserID, &a.FamilyID, &a.Type, &a.Status, &a.Lat, &a.Lon, &a.Note, &a.ShareToken, &a.CreatedAt)
	if err == pgx.ErrNoRows && req.ClientID != "" {
		// Lost a race with an identical replay: that one already did the work.
		if prior, ok := s.priorAlert(r, claims.UserID, req.ClientID); ok {
			writeJSON(w, http.StatusOK, prior)
			return
		}
	}
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create alert")
		return
	}
	_ = s.Pool.QueryRow(r.Context(), `SELECT name FROM users WHERE id = $1`, claims.UserID).Scan(&a.SenderName)

	s.logAudit(r.Context(), claims.UserID, familyID, "alert."+typ, "alert_id="+a.ID, clientIP(r))
	go s.fanOutAlert(a, includeContacts)

	// Counted after the send has started: it can neither delay nor stop it.
	recipients, message := s.alertAudience(r.Context(), a)
	writeJSON(w, http.StatusCreated, alertJSON{
		ID: a.ID, Type: a.Type, Status: a.Status, Lat: a.Lat, Lon: a.Lon, Note: a.Note, CreatedAt: a.CreatedAt,
		Message: message, PositionWithheld: positionWithheld, Recipients: recipients,
	})
}

func (s *Server) fanOutAlert(a alertRow, includeContacts bool) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()

	cs, err := s.senderAlertCircles(ctx, a.UserID, a.FamilyID)
	if err != nil {
		slog.Error("alert: list circles", "err", err)
	}
	s.broadcastAlert(ctx, a, cs)

	var pushSent, pushFailed int
	if s.Push != nil {
		mates, err := s.alertCoMembers(ctx, a.UserID)
		if err != nil {
			slog.Error("alert: list circle members", "err", err)
		}
		pushSent, pushFailed = s.pushRecipientsRender(ctx, a.FamilyID, mates, a.UserID, a.ID, alertMuteCategory(a.Type), nil,
			func(rc pushRecipient) (string, string) { return s.alertPushCopy(rc.Show, a.Type, a.SenderName, a.Note) })
	}

	var smsSent, smsFailed int
	if includeContacts || s.alertLimits().SMSOnCheckIn {
		loc := s.shareURL(a.ShareToken)
		// Contacts are told that the circle knows only when someone is in it.
		// The count is bounded: the texts do not wait for a slow one.
		countCtx, cancelCount := context.WithTimeout(ctx, audienceTimeout)
		mates, err := s.alertMateCount(countCtx, a.UserID, a.FamilyID)
		cancelCount()
		smsBody := alertSMSBody(firstName(a.SenderName), a.Type, loc, err == nil && mates > 0)
		smsSent, smsFailed = s.smsEmergencyContacts(ctx, a, smsBody)
	}
	s.logAudit(ctx, a.UserID, a.FamilyID, "alert.fanout",
		fmt.Sprintf("alert_id=%s push_sent=%d push_failed=%d sms_sent=%d sms_failed=%d",
			a.ID, pushSent, pushFailed, smsSent, smsFailed), "")
}

func (s *Server) fanOutResolved(a alertRow) {
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Second)
	defer cancel()
	name := firstName(a.SenderName)
	if s.hub != nil {
		payload, err := json.Marshal(map[string]any{
			"type":       "alert",
			"alert_type": a.Type,
			"alert_id":   a.ID,
			"status":     "resolved",
			"user_id":    a.UserID,
			"name":       a.SenderName,
		})
		if err == nil {
			cs, _ := s.senderAlertCircles(ctx, a.UserID, a.FamilyID)
			var ids []string
			for _, c := range cs {
				ids = append(ids, c.ID)
			}
			s.hub.broadcastCircles(ids, a.UserID, payload)
			s.hub.broadcastAdmin(payload)
		}
	}
	if s.Push != nil {
		mates, _ := s.alertCoMembers(ctx, a.UserID)
		s.pushRecipientsRender(ctx, a.FamilyID, mates, a.UserID, "", "", nil, func(rc pushRecipient) (string, string) {
			t := nameIf(rc.Show, a.SenderName) + " is safe"
			return t, t
		})
	}
	// Only contacts who actually received the original SMS hear the follow-up.
	s.smsResolvedContacts(ctx, a.ID, name+" marked themselves safe.")
}

func (s *Server) shareURL(token string) string {
	base := strings.TrimRight(s.publicBaseURL(), "/")
	if !strings.HasPrefix(strings.ToLower(base), "https://") {
		return ""
	}
	return base + "/alerts/share/" + token
}

// shareCSP allows nothing but inline styles: the page runs no script and loads
// no third-party resources (the map is an outbound link the viewer may click).
const shareCSP = "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"

func setShareHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("Content-Security-Policy", shareCSP)
	h.Set("Referrer-Policy", "no-referrer")
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("X-Frame-Options", "DENY")
	h.Set("X-Robots-Tag", "noindex, nofollow, noarchive")
	h.Set("Cache-Control", "no-store")
}

// ShareAlert is the public, unauthenticated share page for SMS links.
func (s *Server) ShareAlert(w http.ResponseWriter, r *http.Request) {
	setShareHeaders(w)
	if s.AuthLimit != nil && !s.AuthLimit.Allow(authIPKey("share", clientIP(r)), sharePerIP, shareWindow) {
		http.Error(w, "too many requests", http.StatusTooManyRequests)
		return
	}
	token := chi.URLParam(r, "token")
	if len(token) != shareTokenLen {
		http.NotFound(w, r)
		return
	}
	var a alertRow
	err := s.Pool.QueryRow(r.Context(), `
		SELECT a.id, a.user_id, COALESCE(a.family_id::text, ''), a.type, a.status, a.lat, a.lon, COALESCE(a.note, ''),
		       a.share_token, a.created_at, u.name, a.share_expires_at, a.share_revoked_at
		FROM alerts a JOIN users u ON u.id = a.user_id
		WHERE a.share_token = $1`, token,
	).Scan(&a.ID, &a.UserID, &a.FamilyID, &a.Type, &a.Status, &a.Lat, &a.Lon, &a.Note, &a.ShareToken, &a.CreatedAt, &a.SenderName,
		&a.ShareExpiresAt, &a.ShareRevokedAt)
	if err != nil {
		http.NotFound(w, r)
		return
	}
	switch shareState(a, time.Now()) {
	case shareRevoked:
		http.Error(w, "this link was turned off by the sender", http.StatusGone)
		return
	case shareExpiredState:
		http.Error(w, "this link has expired", http.StatusGone)
		return
	}
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	_, _ = w.Write([]byte(sharePageHTML(a)))
}

func newShareToken() (string, error) {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return hex.EncodeToString(b), nil
}

func firstName(name string) string {
	name = strings.TrimSpace(name)
	if name == "" {
		return "A family member"
	}
	if i := strings.IndexByte(name, ' '); i > 0 {
		return name[:i]
	}
	return name
}

const (
	shareOK = iota
	shareExpiredState
	shareRevoked
)

// shareTokenLen is the hex length of a share token (16 random bytes = 128 bits).
const shareTokenLen = 32

// shareState reports whether a share link may still be served. Rows from before
// the expiry column existed fall back to the 24 h lifetime they had.
func shareState(a alertRow, now time.Time) int {
	if a.ShareRevokedAt != nil {
		return shareRevoked
	}
	exp := a.CreatedAt.Add(24 * time.Hour)
	if a.ShareExpiresAt != nil {
		exp = *a.ShareExpiresAt
	}
	if !now.Before(exp) {
		return shareExpiredState
	}
	return shareOK
}

func alertCopy(typ, name, note string) (title, body string) {
	switch typ {
	case alertHelp:
		title = name + " needs help"
	case alertSOS:
		title = name + " sent SOS"
	default:
		title = name + " checked in"
	}
	body = title
	if note != "" {
		body = title + ": " + note
	}
	return title, body
}

// pushName is the sender name allowed in a push payload when the recipient
// is not known to have opted in: the push provider (ntfy/APNs) only learns who
// it was when VERBOSE_PUSH is on (BSEC-022). Per-recipient code uses nameIf.
func (s *Server) pushName(senderName string) string {
	return nameIf(s.VerbosePush, senderName)
}

// alertPushCopy builds the push title/body for one recipient. Unless show is
// true (recipient opt-in or VERBOSE_PUSH) it carries neither the sender name
// nor the free-text note. It never carries coordinates.
func (s *Server) alertPushCopy(show bool, typ, senderName, note string) (title, body string) {
	if !show && !s.VerbosePush {
		note = ""
	}
	return alertCopy(typ, nameIf(show || s.VerbosePush, senderName), note)
}

// alertSMSBody is the text sent to an emergency contact. It never contains raw
// coordinates: location travels only behind the short-lived share link, and is
// omitted when no https PUBLIC_BASE_URL is configured. circleTold adds that the
// sender's circle is being notified too; it must be false when nobody is.
func alertSMSBody(name, typ, shareURL string, circleTold bool) string {
	action := "checked in"
	switch typ {
	case alertHelp:
		action = "needs help"
	case alertSOS:
		action = "sent an SOS"
	}
	msg := fmt.Sprintf("%s %s via Orbitly.", name, action)
	if circleTold {
		msg += " Their circle is being notified too."
	}
	msg += " Emergency services have NOT been contacted."
	if shareURL != "" {
		msg += " Location (temporary link): " + shareURL
	}
	return msg
}

// sharePageHTML renders the public share page. It contains no script and no
// third-party resources. Coordinates and the map link are shown only while the
// alert is active: once resolved the page no longer reveals where the sender
// was.
func sharePageHTML(a alertRow) string {
	title, _ := alertCopy(a.Type, firstName(a.SenderName), a.Note)
	when := a.CreatedAt.UTC().Format(time.RFC3339)
	var locHTML string
	switch {
	case a.Status != alertStatusActive:
		locHTML = `<p>This alert has been resolved. Location sharing has ended.</p>`
	case a.Lat != nil && a.Lon != nil:
		// %.5f cannot carry markup; the URL holds only the two numbers.
		locHTML = fmt.Sprintf(
			`<p>Last known location: %.5f, %.5f</p>
<p><a href="https://www.openstreetmap.org/?mlat=%.5f&amp;mlon=%.5f#map=16/%.5f/%.5f" rel="noreferrer noopener">Open in OpenStreetMap</a></p>`,
			*a.Lat, *a.Lon, *a.Lat, *a.Lon, *a.Lat, *a.Lon)
	}
	return fmt.Sprintf(`<!DOCTYPE html>
<html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer"><meta name="robots" content="noindex,nofollow">
<title>%s</title>
<style>body{font-family:system-ui,sans-serif;margin:24px;color:#111;max-width:40rem}</style>
</head><body>
<h1>%s</h1>
<p>%s</p>
<p>%s</p>
%s
</body></html>`, html.EscapeString(title), html.EscapeString(title), html.EscapeString(when), html.EscapeString(a.Status), locHTML)
}

// alertMuteCategory maps an alert type to the preference that can silence it.
// SOS and help return "": they are never muted.
func alertMuteCategory(typ string) string {
	if typ == alertCheckIn {
		return "check_in"
	}
	return ""
}
