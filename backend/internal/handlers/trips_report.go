package handlers

import (
	"errors"
	"net/http"
	"sort"
	"strconv"
	"strings"
	"time"

	"github.com/go-chi/chi/v5"
	"github.com/TheTractorHacker/openfamily/backend/internal/circles"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/TheTractorHacker/openfamily/backend/internal/trips"
)

// Weekly/monthly family driving report and per-trip events. Events are GPS
// ESTIMATES (see docs/driving.md) and as sensitive as trips: a viewer needs a
// circle in common with the subject AND the subject must share their location
// in that circle (circles.Authz.SharedWith).

// eventCounts holds per-kind event counts. PhoneUse comes only from the phone
// sensor: a number for members with driving_sensor_enabled AND
// driving_phone_use_enabled (a separate opt-in), otherwise null.
type eventCounts struct {
	Speeding   int  `json:"speeding"`
	HardBrake  int  `json:"hard_brake"`
	RapidAccel int  `json:"rapid_accel"`
	PhoneUse   *int `json:"phone_use"`

	phone int // accumulated before the enabled rule is applied
}

// finalizePhoneUse exposes the phone_use count only for members who opted in to phone-use detection.
func (c *eventCounts) finalizePhoneUse(enabled bool) {
	c.PhoneUse = nil
	if enabled {
		n := c.phone
		c.PhoneUse = &n
	}
}

func (c *eventCounts) add(kind string, n int) {
	switch kind {
	case trips.EventSpeeding:
		c.Speeding += n
	case trips.EventHardBrake:
		c.HardBrake += n
	case trips.EventRapidAccel:
		c.RapidAccel += n
	case trips.EventPhoneUse:
		c.phone += n
	}
}

type reportTotals struct {
	Drives         int         `json:"drives"`
	DistanceM      float64     `json:"distance_m"`
	TopSpeedMps    float64     `json:"top_speed_mps"`
	TopSpeedUserID *string     `json:"top_speed_user_id"`
	Events         eventCounts `json:"events"`
}

type reportMember struct {
	UserID         string      `json:"user_id"`
	Name           string      `json:"name"`
	Drives         int         `json:"drives"`
	DistanceM      float64     `json:"distance_m"`
	TopSpeedMps    float64     `json:"top_speed_mps"`
	Events         eventCounts `json:"events"`
	PreviousEvents eventCounts `json:"previous_events"`

	sensor        bool
	phoneUse      bool // sensor AND phone-use opt-in
	prevDrives    int
	prevDistanceM float64
	prevTopSpeed  float64
}

type reportThresholds struct {
	SpeedingMps     float64 `json:"speeding_mps"`
	SpeedingSeconds float64 `json:"speeding_seconds"`
	HardBrakeMps2   float64 `json:"hard_brake_mps2"`
	RapidAccelMps2  float64 `json:"rapid_accel_mps2"`
}

type reportPeriod struct {
	start, end, prevStart, prevEnd time.Time // [start,end) instants
	startDay, endDay               string    // local calendar days, end inclusive
	prevStartDay, prevEndDay       string
	// times[i] is when the i-th member's trips count for the viewer: see
	// history_floor.go. No limit for the viewer's own.
	times []string
}

// computeReportPeriod resolves the week (Monday start) or month containing
// startDay (YYYY-MM-DD, local) or, when empty, containing now, using a fixed
// UTC offset to derive the local date.
func computeReportPeriod(period, startDay string, now time.Time, offsetMin int) (reportPeriod, string) {
	loc := time.FixedZone("", offsetMin*60)
	date := now.In(loc)
	if startDay != "" {
		d, err := time.ParseInLocation("2006-01-02", startDay, loc)
		if err != nil {
			return reportPeriod{}, "start must be YYYY-MM-DD"
		}
		date = d
	}
	if period != "week" && period != "month" {
		return reportPeriod{}, "period must be week or month"
	}
	from, to, _ := periodBounds(period, date, loc)
	var pf time.Time
	if period == "week" {
		pf = from.AddDate(0, 0, -7)
	} else {
		pf = from.AddDate(0, -1, 0)
	}
	const dayFmt = "2006-01-02"
	return reportPeriod{
		start: from, end: to, prevStart: pf, prevEnd: from,
		startDay: from.Format(dayFmt), endDay: to.AddDate(0, 0, -1).Format(dayFmt),
		prevStartDay: pf.Format(dayFmt), prevEndDay: from.AddDate(0, 0, -1).Format(dayFmt),
	}, ""
}

// canViewSubject reports whether viewer may see subject's trips under the
// circle rules: themselves, or a common circle where subject shares location.
func (s *Server) canViewSubject(r *http.Request, viewerID, subjectID string) (bool, error) {
	if viewerID == subjectID {
		return true, nil
	}
	shared, err := circles.New(s.Pool).SharedWith(r.Context(), viewerID, subjectID)
	return len(shared) > 0, err
}

// drivingScope resolves whose driving the caller reads in the driving report
// and the weekly summary, and from when: the people who currently share their
// location with the caller in the chosen circle(s), each with the times the
// caller may read (history_floor.go; no limit for the caller). Without circle_id it is
// the caller's family circle; a caller with no family (circle invites only)
// gets all their circles, as in ListMembers. With several circles a person's
// times come only from the circles in which that person shares, so an old
// membership elsewhere never opens older trips. It writes the error response
// itself.
func (s *Server) drivingScope(w http.ResponseWriter, r *http.Request, viewerID string) (ids, times []string, ok bool) {
	ctx := r.Context()
	az := circles.New(s.Pool)
	scope := []string{strings.ToLower(r.URL.Query().Get("circle_id"))}
	if scope[0] == "" {
		fam, err := s.familyIDForUser(ctx, viewerID)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "failed to load circle")
			return nil, nil, false
		}
		scope[0] = fam
		if fam == "" {
			if scope, err = az.CircleIDs(ctx, viewerID); err != nil {
				writeError(w, http.StatusInternalServerError, "failed to load circle")
				return nil, nil, false
			}
		}
	}
	mine := map[string]bool{}
	for _, id := range scope {
		_, err := az.RequireMember(ctx, viewerID, id)
		if errors.Is(err, circles.ErrNotFound) && len(scope) > 1 {
			continue // left or ended since the list was read
		}
		if err != nil {
			circleAuthError(w, err)
			return nil, nil, false
		}
		mine[id] = true
	}
	if len(mine) == 0 {
		circleAuthError(w, circles.ErrNotFound)
		return nil, nil, false
	}
	byMember, err := az.MemberCircles(ctx, viewerID, scope)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load members")
		return nil, nil, false
	}
	ids, times = []string{}, []string{}
	for uid, cs := range byMember {
		var through []string
		for _, c := range cs {
			if c.Sharing && mine[c.CircleID] {
				through = append(through, c.CircleID)
			}
		}
		if len(through) == 0 {
			continue
		}
		seen, err := s.visibleTimesIn(ctx, viewerID, uid, through)
		if err != nil {
			writeError(w, http.StatusInternalServerError, "failed to load members")
			return nil, nil, false
		}
		ids, times = append(ids, uid), append(times, string(seen))
	}
	return ids, times, true
}

// TripsReport is the family driving report. GET /trips/report?period=week|month&start=YYYY-MM-DD&utc_offset_minutes=&circle_id=
func (s *Server) TripsReport(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	q := r.URL.Query()
	period := q.Get("period")
	if period == "" {
		period = "week"
	}
	offset := 0
	if v := q.Get("utc_offset_minutes"); v != "" {
		n, err := strconv.Atoi(v)
		if err != nil || n < -14*60 || n > 14*60 {
			writeError(w, http.StatusBadRequest, "utc_offset_minutes must be between -840 and 840")
			return
		}
		offset = n
	}
	per, msg := computeReportPeriod(period, q.Get("start"), time.Now(), offset)
	if msg != "" {
		writeError(w, http.StatusBadRequest, msg)
		return
	}

	ids, times, ok := s.drivingScope(w, r, claims.UserID)
	if !ok {
		return
	}
	per.times = times

	members := map[string]*reportMember{}
	nameRows, err := s.Pool.Query(r.Context(), `SELECT id::text, name, driving_sensor_enabled, (driving_sensor_enabled AND driving_phone_use_enabled) FROM users WHERE id = ANY($1::uuid[])`, ids)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load members")
		return
	}
	for nameRows.Next() {
		m := &reportMember{}
		if err := nameRows.Scan(&m.UserID, &m.Name, &m.sensor, &m.phoneUse); err == nil {
			members[m.UserID] = m
		}
	}
	nameRows.Close()

	// Trips are hidden past retention, like everywhere else; rows older than
	// that simply contribute nothing.
	tripRows, err := s.Pool.Query(r.Context(), `
		SELECT t.user_id::text, (started_at >= $3) AS cur, count(*), COALESCE(sum(distance_m), 0), COALESCE(max(max_speed_mps), 0)
		FROM trips t
		JOIN `+readTimesSQL("$1", "$5")+` f ON f.uid = t.user_id
		WHERE t.user_id = ANY($1::uuid[]) AND mode = 'driving' AND started_at >= $2 AND started_at < $4
		  AND `+tripSeenSQL("f.times", "t.started_at", "t.ended_at")+`
		GROUP BY 1, 2`, ids, per.prevStart, per.start, per.end, per.times)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load trips")
		return
	}
	for tripRows.Next() {
		var uid string
		var cur bool
		var n int
		var dist, top float64
		if err := tripRows.Scan(&uid, &cur, &n, &dist, &top); err != nil {
			continue
		}
		m := members[uid]
		if m == nil {
			continue
		}
		if cur {
			m.Drives, m.DistanceM, m.TopSpeedMps = n, dist, top
		} else {
			m.prevDrives, m.prevDistanceM, m.prevTopSpeed = n, dist, top
		}
	}
	tripRows.Close()

	evRows, err := s.Pool.Query(r.Context(), `
		SELECT t.user_id::text, kind, (t.started_at >= $3) AS cur, count(*)
		FROM trip_events_effective t LEFT JOIN trips tr ON tr.id = t.trip_id
		JOIN `+readTimesSQL("$1", "$5")+` f ON f.uid = t.user_id
		WHERE t.user_id = ANY($1::uuid[]) AND t.started_at >= $2 AND t.started_at < $4
		  AND `+eventSeenSQL+`
		GROUP BY 1, 2, 3`, ids, per.prevStart, per.start, per.end, per.times)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load events")
		return
	}
	for evRows.Next() {
		var uid, kind string
		var cur bool
		var n int
		if err := evRows.Scan(&uid, &kind, &cur, &n); err != nil {
			continue
		}
		m := members[uid]
		if m == nil {
			continue
		}
		if cur {
			m.Events.add(kind, n)
		} else {
			m.PreviousEvents.add(kind, n)
		}
	}
	evRows.Close()

	days, recent, err := s.reportDays(r.Context(), ids, per, offset, members)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load trips")
		return
	}

	list := make([]*reportMember, 0, len(members))
	for _, m := range members {
		list = append(list, m)
	}
	sort.Slice(list, func(a, b int) bool {
		if list[a].Name != list[b].Name {
			return list[a].Name < list[b].Name
		}
		return list[a].UserID < list[b].UserID
	})
	var cur, prev reportTotals
	sensorMembers := []string{}
	phoneMembers := []string{}
	curPhone, prevPhone, anySensor := 0, 0, false
	out := make([]reportMember, 0, len(list))
	for _, m := range list {
		m.Events.finalizePhoneUse(m.phoneUse)
		m.PreviousEvents.finalizePhoneUse(m.phoneUse)
		if m.sensor {
			sensorMembers = append(sensorMembers, m.UserID)
		}
		if m.phoneUse {
			anySensor = true
			phoneMembers = append(phoneMembers, m.UserID)
			curPhone += m.Events.phone
			prevPhone += m.PreviousEvents.phone
		}
		cur.Drives += m.Drives
		cur.DistanceM += m.DistanceM
		if m.TopSpeedMps > cur.TopSpeedMps {
			id := m.UserID
			cur.TopSpeedMps, cur.TopSpeedUserID = m.TopSpeedMps, &id
		}
		prev.Drives += m.prevDrives
		prev.DistanceM += m.prevDistanceM
		if m.prevTopSpeed > prev.TopSpeedMps {
			id := m.UserID
			prev.TopSpeedMps, prev.TopSpeedUserID = m.prevTopSpeed, &id
		}
		for _, p := range []struct {
			dst *eventCounts
			src eventCounts
		}{{&cur.Events, m.Events}, {&prev.Events, m.PreviousEvents}} {
			p.dst.Speeding += p.src.Speeding
			p.dst.HardBrake += p.src.HardBrake
			p.dst.RapidAccel += p.src.RapidAccel
		}
		out = append(out, *m)
	}
	if anySensor {
		cur.Events.PhoneUse, prev.Events.PhoneUse = &curPhone, &prevPhone
	}
	ep := s.tripStore().EventParams
	writeJSON(w, http.StatusOK, map[string]any{
		"period": period, "start": per.startDay, "end": per.endDay,
		"prev_start": per.prevStartDay, "prev_end": per.prevEndDay,
		"totals": cur, "previous_totals": prev, "members": out, "sensor_members": sensorMembers, "phone_use_members": phoneMembers,
		"days": days, "recent_trips": recent,
		"thresholds": reportThresholds{SpeedingMps: ep.SpeedingMps, SpeedingSeconds: ep.SpeedingSeconds,
			HardBrakeMps2: ep.HardBrakeMps2, RapidAccelMps2: ep.RapidAccelMps2},
		"estimated": true,
	})
}

// TripEvents lists a trip's driving events. GET /trips/{id}/events
func (s *Server) TripEvents(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	st := s.tripStore()
	trip, err := st.Get(r.Context(), chi.URLParam(r, "id"))
	if err != nil {
		// Missing, malformed id and lookup errors all answer 404 (no probing).
		writeError(w, http.StatusNotFound, "trip not found")
		return
	}
	ok, err := s.canViewSubject(r, claims.UserID, trip.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to authorize")
		return
	}
	if !ok || !s.tripVisible(r.Context(), claims.UserID, trip.UserID, trip.StartedAt, trip.EndedAt) {
		writeError(w, http.StatusNotFound, "trip not found")
		return
	}
	ev, passenger := s.tripEventsView(r.Context(), st, claims.UserID, trip)
	writeJSON(w, http.StatusOK, map[string]any{"trip_id": trip.ID, "estimated": true, "events": ev, "passenger": passenger})
}
