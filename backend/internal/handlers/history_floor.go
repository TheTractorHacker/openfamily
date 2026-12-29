package handlers

import (
	"context"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/circles"
)

// Which times of a person's location history, trips and driving events another
// person may read. Per circle that lets the viewer see the member: from the
// moment both were in it (the later of the two join times), without the times
// the member had sharing switched off there. Several circles add up. Times in
// which the member had paused all sharing are never readable. So neither
// joining a circle nor inviting someone opens anyone's past, and a pause stays
// private after it ends. A user's own data is never limited.
//
// The rule lives in the database (location_visible_times, migration 000434) so
// that lists, reports and single lookups cannot drift apart. Live positions and
// SOS do not use it.

// visibleTimes is a set of times as a Postgres tstzmultirange literal.
type visibleTimes string

const allTimes visibleTimes = "{(,)}"

// tripSeenSQL is the predicate "the whole trip lies in the visible times".
// Trips that only partly do are left out entirely. times is a tstzmultirange
// expression; read it from a literal once per query, not per row (timesSQL,
// readTimesSQL), because someone who pauses often has a long one.
func tripSeenSQL(times, started, ended string) string {
	return times + " @> tstzrange(" + started + ", GREATEST(" + started + ", " + ended + "), '[]')"
}

// timesSQL is the visibleTimes literal in parameter param as a tstzmultirange.
func timesSQL(param string) string { return "(SELECT " + param + "::text::tstzmultirange)" }

// readTimesSQL is a table (uid, times) made of a parameter with user ids and one
// with their visibleTimes literals.
func readTimesSQL(ids, times string) string {
	return "(WITH m AS MATERIALIZED (SELECT x.uid, x.t::tstzmultirange AS times FROM unnest(" + ids + "::uuid[], " + times + "::text[]) AS x(uid, t)) SELECT * FROM m)"
}

// eventSeenSQL is tripSeenSQL for a driving event t with its trip tr (LEFT
// JOIN): the whole trip must be visible, or the event itself when it belongs to
// none. f.times holds the times.
var eventSeenSQL = tripSeenSQL("f.times", "COALESCE(tr.started_at, t.started_at)", "COALESCE(tr.ended_at, t.ended_at, t.started_at)")

// visibleTimesIn returns when viewer may read subject's data through circleIDs.
func (s *Server) visibleTimesIn(ctx context.Context, viewerID, subjectID string, circleIDs []string) (visibleTimes, error) {
	if viewerID == subjectID {
		return allTimes, nil
	}
	if circleIDs == nil {
		circleIDs = []string{}
	}
	var out visibleTimes
	err := s.Pool.QueryRow(ctx, `SELECT location_visible_times($1::uuid, $2::uuid, $3::uuid[])::text`,
		viewerID, subjectID, circleIDs).Scan((*string)(&out))
	return out, err
}

// visibleTimesFor is visibleTimesIn over every circle through which viewer
// currently sees subject.
func (s *Server) visibleTimesFor(ctx context.Context, viewerID, subjectID string) (visibleTimes, error) {
	if viewerID == subjectID {
		return allTimes, nil
	}
	shared, err := circles.New(s.Pool).SharedWith(ctx, viewerID, subjectID)
	if err != nil {
		return "", err
	}
	return s.visibleTimesIn(ctx, viewerID, subjectID, shared)
}

// unpausedTimes is what a reader outside the circles (a server admin) may read
// of subject: everything but the pauses, or everything when it is themselves.
func (s *Server) unpausedTimes(ctx context.Context, viewerID, subjectID string) (visibleTimes, error) {
	if viewerID == subjectID {
		return allTimes, nil
	}
	var out visibleTimes
	err := s.Pool.QueryRow(ctx, `SELECT location_unpaused_times($1::uuid)::text`, subjectID).Scan((*string)(&out))
	return out, err
}

type timeWindow struct{ from, to time.Time }

// windowsWithin cuts [from, to) down to the visible times, oldest first.
func (s *Server) windowsWithin(ctx context.Context, times visibleTimes, from, to time.Time) ([]timeWindow, error) {
	if times == allTimes {
		return []timeWindow{{from, to}}, nil
	}
	rows, err := s.Pool.Query(ctx, `
		SELECT lower(r), upper(r)
		FROM unnest($1::text::tstzmultirange * tstzmultirange(tstzrange($2, $3))) AS r
		ORDER BY 1`, string(times), from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []timeWindow{}
	for rows.Next() {
		var w timeWindow
		if err := rows.Scan(&w.from, &w.to); err != nil {
			return nil, err
		}
		out = append(out, w)
	}
	return out, rows.Err()
}

// tripVisible reports whether viewer may read a trip of subject. A lookup
// failure hides the trip.
func (s *Server) tripVisible(ctx context.Context, viewerID, subjectID string, startedAt, endedAt time.Time) bool {
	if viewerID == subjectID {
		return true
	}
	times, err := s.visibleTimesFor(ctx, viewerID, subjectID)
	if err != nil {
		return false
	}
	var ok bool
	err = s.Pool.QueryRow(ctx, `SELECT `+tripSeenSQL(timesSQL("$1"), "$2::timestamptz", "$3::timestamptz"),
		string(times), startedAt, endedAt).Scan(&ok)
	return err == nil && ok
}
