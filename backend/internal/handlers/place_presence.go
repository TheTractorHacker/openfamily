package handlers

import (
	"context"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/models"
)

// placePresence derives, per user, where they are relative to saved places
// from the geofence_events log (no extra state is stored). For each geofence
// the latest event decides inside/outside. A user inside at least one place is
// "at" the most recently entered one; otherwise their most recent exit gives
// "left". Users with no events, or whose place was deleted, are omitted.
//
// Only places viewerID may read count (placeReadableSQL), so a family's place
// names never reach a circle member outside that family. The subject must still
// be in the family too: its geofences stop being evaluated for someone who left,
// so their last event there would stay "at" forever.
//
// Others learn no moment they may not read (history_floor.go): a departure from
// such a time is left out, and someone who is still at the place they reached
// then counts as there since the last moment that is readable.
func (s *Server) placePresence(ctx context.Context, viewerID string, userIDs []string) (map[string]*models.PlacePresence, error) {
	out := map[string]*models.PlacePresence{}
	if len(userIDs) == 0 {
		return out, nil
	}
	rows, err := s.Pool.Query(ctx, `
		WITH f AS MATERIALIZED (
			SELECT uid, location_visible_times($2::uuid, uid, ARRAY(SELECT circle_id FROM live_circle_members WHERE user_id = uid)) AS times
			FROM unnest($1::uuid[]) AS uid)
		SELECT DISTINCT ON (user_id) user_id, place_id, name, state,
		       CASE WHEN f.times @> ts THEN ts
		            ELSE COALESCE((SELECT max(lower(r)) FROM unnest(f.times) AS r WHERE lower(r) <= now()), now()) END
		FROM (
			SELECT l.user_id, l.place_id, p.name, l.ts,
			       CASE l.event_type WHEN 'enter' THEN 'at' ELSE 'left' END AS state
			FROM (
				SELECT DISTINCT ON (user_id, geofence_id)
				       user_id, geofence_id, place_id, event_type, ts
				FROM geofence_events
				WHERE user_id = ANY($1::uuid[]) AND place_id IS NOT NULL
				ORDER BY user_id, geofence_id, ts DESC
			) l
			JOIN users su ON su.id = l.user_id
			JOIN places p ON p.id = l.place_id AND p.circle_id IS NULL AND p.family_id = su.family_id AND `+placeReadableSQL("p", "$2::uuid")+`
		) x JOIN f ON f.uid = x.user_id
		WHERE f.times @> ts OR (state = 'at' AND NOT isempty(f.times))
		ORDER BY user_id, (state = 'at') DESC, ts DESC`, userIDs, viewerID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var (
			uid, placeID, name, state string
			ts                        time.Time
		)
		if err := rows.Scan(&uid, &placeID, &name, &state, &ts); err != nil {
			return nil, err
		}
		out[uid] = &models.PlacePresence{PlaceID: placeID, PlaceName: name, State: state, Since: ts}
	}
	return out, rows.Err()
}
