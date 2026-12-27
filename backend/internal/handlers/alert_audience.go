package handlers

import (
	"context"
	"log/slog"
	"time"
)

// What the sender of an alert is told about who can be reached. The answer
// must never claim more than is true: people are counted from the same rules
// the fan-out uses, and 0 is said plainly. Being counted means the person is
// told by the server, not that their phone is switched on.

// noEmergencyServicesNote ends every answer to a sender: Orbitly never
// contacts emergency services.
const noEmergencyServicesNote = "Emergency services were not contacted; call your local emergency number if you need them."

// audienceTimeout bounds the count. The alert is already on its way, and a
// sender waiting for an answer is worse than one without a number.
const audienceTimeout = 2 * time.Second

// crashMuteCategory is the notification setting that silences crash pushes.
const crashMuteCategory = "safety_incidents"

// alertMateCount counts the people an alert goes to: everyone in a live circle
// with the sender plus their legacy family, each once, never the sender.
func (s *Server) alertMateCount(ctx context.Context, senderID, familyID string) (int, error) {
	var n int
	err := s.Pool.QueryRow(ctx, `
		SELECT count(*) FROM (
			SELECT v.user_id FROM live_circle_members m
			JOIN live_circle_members v ON v.circle_id = m.circle_id
			WHERE m.user_id = $1 AND v.user_id <> $1
			UNION
			SELECT u.id FROM users u WHERE u.family_id = $2::uuid AND u.id <> $1) x`,
		senderID, nullableUUID(familyID)).Scan(&n)
	return n, err
}

// alertContactCount counts the emergency contacts that alert a can still text
// under the SMS limits.
func (s *Server) alertContactCount(ctx context.Context, a alertRow) (int, error) {
	if !s.SMSEnabled() {
		return 0, nil
	}
	var n int
	if err := s.Pool.QueryRow(ctx, `SELECT count(*) FROM emergency_contacts WHERE user_id = $1`, a.UserID).Scan(&n); err != nil || n == 0 {
		return 0, err
	}
	sender, family, err := s.smsLeft(ctx, a)
	if err != nil {
		return 0, err
	}
	return max(0, min(n, s.alertLimits().SMSMaxRecipients, sender, family)), nil
}

// alertAudience returns how many people can be told about alert a and the
// matching sentence for its sender. The count is nil when it could not be read.
func (s *Server) alertAudience(ctx context.Context, a alertRow) (*int, string) {
	ctx, cancel := context.WithTimeout(ctx, audienceTimeout)
	defer cancel()
	mates, err := s.alertMateCount(ctx, a.UserID, a.FamilyID)
	texted := 0
	if err == nil && (a.Type == alertSOS || s.alertLimits().SMSOnCheckIn) {
		texted, err = s.alertContactCount(ctx, a)
	}
	if err != nil {
		slog.Error("alert: count recipients", "err", err)
		return nil, "Your alert is being sent. " + noEmergencyServicesNote
	}
	n := mates + texted
	return &n, alertAudienceMessage(mates, texted)
}

func alertAudienceMessage(mates, texted int) string {
	switch {
	case mates > 0:
		return "Your circle is being notified. " + noEmergencyServicesNote
	case texted > 0:
		return "Nobody else is in your circle. Your emergency contacts are being texted. " + noEmergencyServicesNote
	}
	return "Nobody else is in your circle, so nobody was told. " + noEmergencyServicesNote
}

// crashAlreadyTold reports whether crashID is a repeat (another report within
// 10 minutes, so it is not announced) and whether the circle has heard, or is
// hearing right now, about it or about the report it repeats. An earlier report
// that reached nobody (sharing was paused then) still keeps a repeat quiet, so
// the sender must not be told that the circle knows.
func (s *Server) crashAlreadyTold(ctx context.Context, userID, crashID string) (repeat, told bool, err error) {
	repeat = s.otherRecentCrash(ctx, userID, crashID)
	// announceCrash writes a crash.detected entry only when it had someone to
	// tell. A new report is still being announced, so it has no entry yet.
	err = s.Pool.QueryRow(ctx, `
		SELECT EXISTS (
			SELECT 1 FROM crash_events c
			JOIN audit_log a ON a.user_id = c.user_id AND a.action = 'crash.detected'
			 AND a.created_at >= c.created_at AND a.detail LIKE 'crash_id=' || c.id::text || ' %'
			WHERE c.user_id = $1 AND (c.id = $2 OR c.occurred_at > now() - interval '10 minutes'))
		  OR (NOT $3 AND EXISTS (
			SELECT 1 FROM crash_events WHERE id = $2 AND created_at > now() - interval '1 minute'))`,
		userID, crashID, repeat).Scan(&told)
	return repeat, told, err
}

// crashRecipients is alertAudience for a crash report, whose audience is
// smaller: only people the person currently shares their location with, and
// not those who switched crash notifications off.
func (s *Server) crashRecipients(ctx context.Context, userID, crashID string) (*int, string) {
	ctx, cancel := context.WithTimeout(ctx, audienceTimeout)
	defer cancel()
	n := 0
	if s.Push != nil { // crash reports go out by push only
		people, err := s.crashAudience(ctx, userID)
		if err != nil {
			slog.Error("crash: count recipients", "err", err)
			return nil, "Your crash report was saved. " + noEmergencyServicesNote
		}
		muted := s.usersMuted(ctx, crashMuteCategory)
		for id := range people {
			if !muted[id] {
				n++
			}
		}
	}
	if n == 0 {
		return &n, "Nobody could be told about this crash. " + noEmergencyServicesNote
	}
	repeat, told, err := s.crashAlreadyTold(ctx, userID, crashID)
	switch {
	case err != nil:
		slog.Error("crash: look up earlier announcement", "err", err)
		return nil, "Your crash report was saved. " + noEmergencyServicesNote
	case !told:
		n = 0
		return &n, "Nobody was told about this crash. " + noEmergencyServicesNote
	case repeat:
		return &n, "You already had a crash report a few minutes ago, so your circle is not told again. " + noEmergencyServicesNote
	}
	return &n, "Your circle is being told about a possible crash. " + noEmergencyServicesNote
}
