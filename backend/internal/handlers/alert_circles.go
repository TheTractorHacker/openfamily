package handlers

import (
	"context"
	"strings"
)

// Alerts (SOS, help, check-in) reach everyone who shares a LIVE circle with
// the sender, plus the sender's legacy family (users.family_id), each person
// once. Users who belong only to app-made circles have no family, so their
// alerts are stored with family_id NULL and found through circle membership.
//
// Authorization rule for reading and acknowledging an alert (alertVisibleSQL):
//   - the sender, always;
//   - a member of the alert's legacy family, while the sender is still in it or
//     shares a circle with them. After the sender left, only an SOS or other
//     alert that is still active stays, for a day: help must not be cut off;
//   - for sos/help/check_in only: someone who CURRENTLY shares a live circle
//     with the sender. Leaving or being removed from the circle, or the circle
//     ending or expiring, ends access at once. History is limited to alerts
//     raised after both of them were in that circle, except an alert that is
//     still active, which anyone now in the circle can see and answer.
// Coordinates are shown only while the alert is active, and only through a circle in which the server
// may hold the sender's plaintext (alertCoordsVisibleSQL): a private
// (end-to-end encrypted) circle never sees a server-side position.

// alertSafetyTypes are the alert types that fan out through circles. Bubble
// alerts keep their own owner-only rules.
const alertSafetyTypesSQL = `('sos','help','check_in')`

type alertCircle struct {
	ID        string
	Plaintext bool // the server may hold the sender's plaintext for this circle
}

// senderAlertCircles lists the sender's live circles, plus the legacy family
// when it is not among them, with whether plaintext of the sender is allowed
// in each.
func (s *Server) senderAlertCircles(ctx context.Context, userID, familyID string) ([]alertCircle, error) {
	rows, err := s.Pool.Query(ctx, `
		SELECT m.circle_id::text, COALESCE(e2ee_member_plaintext_ok(m.circle_id, m.user_id), FALSE)
		FROM live_circle_members m WHERE m.user_id = $1
		ORDER BY m.circle_id`, userID)
	if err != nil {
		return nil, err
	}
	var out []alertCircle
	seenFamily := false
	for rows.Next() {
		var c alertCircle
		if err := rows.Scan(&c.ID, &c.Plaintext); err != nil {
			rows.Close()
			return nil, err
		}
		if c.ID == familyID {
			seenFamily = true
		}
		out = append(out, c)
	}
	rows.Close()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	if familyID != "" && !seenFamily {
		out = append(out, alertCircle{ID: familyID, Plaintext: s.memberPlaintextOK(ctx, familyID, userID)})
	}
	return out, nil
}

// alertCoMembers returns everyone (but the sender) who shares a live circle
// with the sender.
func (s *Server) alertCoMembers(ctx context.Context, senderID string) ([]string, error) {
	rows, err := s.Pool.Query(ctx, `
		SELECT DISTINCT v.user_id::text
		FROM live_circle_members m
		JOIN live_circle_members v ON v.circle_id = m.circle_id AND v.user_id <> m.user_id
		WHERE m.user_id = $1`, senderID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []string{}
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			return nil, err
		}
		out = append(out, id)
	}
	return out, rows.Err()
}

func circleIDsWhere(cs []alertCircle, plaintext bool) []string {
	var out []string
	for _, c := range cs {
		if c.Plaintext == plaintext {
			out = append(out, c.ID)
		}
	}
	return out
}

// alertVisibleSQL is the predicate "viewer may see alert a". viewer is a SQL
// expression of type uuid (e.g. "$4::uuid").
func alertVisibleSQL(a, viewer string) string {
	return strings.NewReplacer("{a}", a, "{v}", viewer).Replace(`({a}.user_id = {v}
		OR ({a}.family_id IS NOT NULL AND {a}.family_id = (SELECT vu.family_id FROM users vu WHERE vu.id = {v})
			AND (({a}.status = 'active' AND {a}.created_at > now() - interval '24 hours')
				OR {a}.family_id = (SELECT su.family_id FROM users su WHERE su.id = {a}.user_id)
				OR EXISTS (SELECT 1 FROM live_circle_members sm JOIN live_circle_members vm ON vm.circle_id = sm.circle_id
					WHERE sm.user_id = {a}.user_id AND vm.user_id = {v})))
		OR ({a}.type IN ` + alertSafetyTypesSQL + ` AND EXISTS (
			SELECT 1 FROM live_circle_members sm
			JOIN live_circle_members vm ON vm.circle_id = sm.circle_id
			WHERE sm.user_id = {a}.user_id AND vm.user_id = {v}
			  AND ({a}.status = 'active' OR (sm.joined_at <= {a}.created_at AND vm.joined_at <= {a}.created_at)))))`)
}

// alertCoordsVisibleSQL is the predicate "viewer may see alert a's stored
// coordinates": the sender, or, while the alert is active, someone reached
// through a circle (or the legacy family) in which the server may hold the
// sender's plaintext. Use it together with alertVisibleSQL.
func alertCoordsVisibleSQL(a, viewer string) string {
	return strings.NewReplacer("{a}", a, "{v}", viewer).Replace(`({a}.user_id = {v}
		OR ({a}.status = 'active' AND (EXISTS (
			SELECT 1 FROM live_circle_members sm
			JOIN live_circle_members vm ON vm.circle_id = sm.circle_id
			WHERE sm.user_id = {a}.user_id AND vm.user_id = {v}
			  AND e2ee_member_plaintext_ok(sm.circle_id, {a}.user_id))
		OR ({a}.family_id IS NOT NULL AND {a}.family_id = (SELECT vu.family_id FROM users vu WHERE vu.id = {v})
			AND e2ee_member_plaintext_ok({a}.family_id, {a}.user_id)))))`)
}
