package handlers

import (
	"context"
	"encoding/json"
	"net/url"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/e2ee"
)

// What other people may read of someone's past: only what was recorded while
// both were in the circle and the person was sharing (history_floor.go).

func gapEnv(t *testing.T) *circleEnv {
	e := newCircleEnv(t)
	s := e.srv
	e.rt.Get("/family/members/{id}/history", s.GetMemberHistory)
	e.rt.Post("/family/history/query", s.HistoryQuery)
	e.rt.Get("/admin/members/{id}/history", s.AdminGetMemberHistory)
	e.rt.Get("/admin/members/{id}/history/export", s.AdminExportMemberHistory)
	e.rt.Get("/trips", s.ListTrips)
	e.rt.Get("/trips/summary", s.TripsSummary)
	e.rt.Get("/trips/report", s.TripsReport)
	e.rt.Get("/trips/weekly-summary", s.WeeklySummary)
	e.rt.Get("/trips/{id}", s.GetTrip)
	e.rt.Get("/trips/{id}/events", s.TripEvents)
	e.rt.Put("/sharing/pause", s.SetSharingPause)
	e.rt.Delete("/sharing/pause", s.ClearSharingPause)
	e.rt.Post("/family/leave", s.LeaveFamily)
	e.rt.Post("/family/members/{id}/location-request", s.RequestMemberLocation)
	return e
}

func (e *circleEnv) pointAt(user string, at time.Time, lat float64) {
	e.t.Helper()
	var dev string
	e.scan(&dev, `INSERT INTO devices (user_id, platform) VALUES ($1,'android') RETURNING id::text`, e.ids[user])
	e.exec(`INSERT INTO locations (device_id, ts, geom, source) VALUES ($1,$2,ST_SetSRID(ST_MakePoint(5,$3),4326),'x')`, dev, at, lat)
}

// gap stores an interval without sharing; circle nil is a pause.
func (e *circleEnv) gap(user string, circle any, from, to time.Time) {
	e.t.Helper()
	e.exec(`INSERT INTO sharing_gaps (user_id, circle_id, started_at, ended_at) VALUES ($1,$2,$3,$4)`, e.ids[user], circle, from, to)
}

func (e *circleEnv) trailLats(viewer, subject string) string {
	e.t.Helper()
	n := time.Now().UTC()
	q := url.Values{"from": {n.Add(-20 * time.Hour).Format(time.RFC3339)}, "to": {n.Add(time.Minute).Format(time.RFC3339)}}.Encode()
	code, _, raw := e.do(viewer, "GET", "/family/members/"+e.ids[subject]+"/history?"+q, nil)
	if code != 200 {
		e.t.Fatalf("%s reads %s: %d %s", viewer, subject, code, raw)
	}
	var out historyOut
	if err := json.Unmarshal(raw, &out); err != nil {
		e.t.Fatal(err)
	}
	return latsOf(out.Trail)
}

func latsOf(trail []trailPoint) string {
	var b []string
	for _, p := range trail {
		b = append(b, time.Unix(int64(p.Lat+.5), 0).UTC().Format("05"))
	}
	return strings.Join(b, ",")
}

func (e *circleEnv) tripOf(user string, at time.Time) string {
	e.t.Helper()
	e.driveAt(user, at)
	var id string
	e.scan(&id, `SELECT id::text FROM trips WHERE user_id = $1 AND started_at = $2`, e.ids[user], at)
	return id
}

func (e *circleEnv) tripCount(viewer, subject string) int {
	e.t.Helper()
	m := e.mustCode(viewer, "GET", "/trips?user_id="+e.ids[subject], nil, 200)
	return len(m["trips"].([]any))
}

func TestOthersReadHistoryOnlyFromTheMembersJoinOn(t *testing.T) {
	e := gapEnv(t)
	c := e.createCircle("A", "Join", "B")
	now := time.Now().UTC().Truncate(time.Second)
	e.exec(`UPDATE circle_members SET joined_at = $3 WHERE circle_id = $1 AND user_id = $2`, c, e.ids["B"], now.Add(-2*time.Hour))
	e.pointAt("B", now.Add(-5*time.Hour), 11)
	e.pointAt("B", now.Add(-time.Hour), 12)
	e.pointAt("A", now.Add(-5*time.Hour), 21)
	old, recent := e.tripOf("B", now.Add(-5*time.Hour)), e.tripOf("B", now.Add(-time.Hour))

	if got := e.trailLats("A", "B"); got != "12" {
		t.Errorf("trail of the new member: %s", got)
	}
	if got := e.trailLats("B", "B"); got != "11,12" {
		t.Errorf("own trail: %s", got)
	}
	if got := e.trailLats("B", "A"); got != "" {
		t.Errorf("the new member reads the older trail: %s", got)
	}
	code, _, raw := e.do("A", "POST", "/family/history/query", map[string]any{"member_id": e.ids["B"],
		"windows": []map[string]string{{"from": now.Add(-6 * time.Hour).Format(time.RFC3339), "to": now.Format(time.RFC3339)}}})
	if code != 200 || strings.Contains(string(raw), `"lat":11`) || !strings.Contains(string(raw), `"lat":12`) {
		t.Errorf("history query: %d %s", code, raw)
	}
	if n := e.tripCount("A", "B"); n != 1 {
		t.Errorf("trips listed: %d", n)
	}
	for _, p := range []string{"/trips/", "/trips/%/events"} {
		path := func(id string) string {
			if strings.Contains(p, "%") {
				return strings.Replace(p, "%", id, 1)
			}
			return p + id
		}
		e.mustCode("A", "GET", path(old), nil, 404)
		e.mustCode("A", "GET", path(recent), nil, 200)
		e.mustCode("B", "GET", path(old), nil, 200)
	}
	// A second, longer shared circle opens what it covers.
	e.createCircle("A", "Longer", "B")
	if got := e.trailLats("A", "B"); got != "11,12" {
		t.Errorf("trail through the longer circle: %s", got)
	}
	e.mustCode("A", "GET", "/trips/"+old, nil, 200)
}

func TestReportsCountOnlyFromTheMembersJoinOn(t *testing.T) {
	e := gapEnv(t)
	c := e.createCircle("A", "Reports", "B")
	per := thisWeek(t)
	joined := per.start.Add(24 * time.Hour)
	for _, at := range []time.Time{per.prevStart.Add(24 * time.Hour), per.start.Add(time.Hour), joined.Add(time.Hour)} {
		e.driveAt("A", at)
		e.driveAt("B", at)
	}
	e.exec(`UPDATE circle_members SET joined_at = $3 WHERE circle_id = $1 AND user_id = $2`, c, e.ids["B"], joined)
	e.wantCounts("weekly", e.weekly("A", "?circle_id="+c), map[string]driveCount{"UserA": {2, 1, 2, 1}, "UserB": {1, 0, 1, 0}})
	e.wantCounts("weekly, new member", e.weekly("B", "?circle_id="+c), map[string]driveCount{"UserA": {1, 0, 1, 0}, "UserB": {2, 1, 2, 1}})

	_, _, raw := e.do("A", "GET", "/trips/report?circle_id="+c, nil)
	var rr reportResp
	if err := json.Unmarshal(raw, &rr); err != nil {
		t.Fatal(err)
	}
	for _, m := range rr.Members {
		if want := map[string]int{"UserA": 2, "UserB": 1}[m.Name]; m.Drives != want || m.Events.HardBrake != want {
			t.Errorf("report %s: %+v want %d", m.Name, m, want)
		}
	}
}

func TestPausedTimeStaysPrivateAfterResuming(t *testing.T) {
	e := gapEnv(t)
	e.createCircle("A", "Pause", "B")
	now := time.Now().UTC().Truncate(time.Second)
	e.pointAt("B", now.Add(-5*time.Hour), 11)
	e.pointAt("B", now.Add(-3*time.Hour), 12)
	e.pointAt("B", now.Add(-time.Hour), 13)
	before := e.tripOf("B", now.Add(-5*time.Hour))
	during := e.tripOf("B", now.Add(-3*time.Hour))
	partly := e.tripOf("B", now.Add(-4*time.Hour-5*time.Minute)) // still driving when the pause began
	e.gap("B", nil, now.Add(-4*time.Hour), now.Add(-2*time.Hour))

	if got := e.trailLats("A", "B"); got != "11,13" {
		t.Errorf("trail: %s", got)
	}
	if got := e.trailLats("B", "B"); got != "11,12,13" {
		t.Errorf("own trail: %s", got)
	}
	if n := e.tripCount("A", "B"); n != 1 {
		t.Errorf("trips listed: %d", n)
	}
	if n := e.tripCount("B", "B"); n != 3 {
		t.Errorf("own trips listed: %d", n)
	}
	e.mustCode("A", "GET", "/trips/"+before, nil, 200)
	for _, id := range []string{during, partly} {
		e.mustCode("A", "GET", "/trips/"+id, nil, 404)
		e.mustCode("A", "GET", "/trips/"+id+"/events", nil, 404)
		e.mustCode("B", "GET", "/trips/"+id, nil, 200)
	}

	// The stop between two visible trips would tell where the pause was spent.
	e.driveAt("B", now.Add(-time.Hour))
	stops := func(viewer string) (trips, stops int) {
		times, err := e.srv.visibleTimesFor(context.Background(), e.ids[viewer], e.ids["B"])
		if err != nil {
			t.Fatal(err)
		}
		sum, err := e.srv.tripStore().SummaryWithin(context.Background(), e.ids["B"], string(times), now.Add(-6*time.Hour), now, 0)
		if err != nil {
			t.Fatal(err)
		}
		return sum.TripCount, len(sum.Stops)
	}
	if trips, n := stops("A"); trips != 2 || n != 0 {
		t.Errorf("summary for others: %d trips, %d stops", trips, n)
	}
	if trips, n := stops("B"); trips != 4 || n == 0 {
		t.Errorf("own summary: %d trips, %d stops", trips, n)
	}
	e.mustCode("A", "GET", "/trips/summary?user_id="+e.ids["B"], nil, 200)
}

func TestVisitsDoNotReachAcrossAPause(t *testing.T) {
	e := gapEnv(t)
	e.createCircle("A", "Visits", "B")
	now := time.Now().UTC().Truncate(time.Second)
	var dev string
	e.scan(&dev, `INSERT INTO devices (user_id, platform) VALUES ($1,'android') RETURNING id::text`, e.ids["B"])
	for m := 0; m <= 180; m += 5 { // three hours in one spot
		e.exec(`INSERT INTO locations (device_id, ts, geom) VALUES ($1,$2,ST_SetSRID(ST_MakePoint(5,45),4326))`, dev, now.Add(-time.Duration(200-m)*time.Minute))
	}
	from, to := now.Add(-140*time.Minute), now.Add(-80*time.Minute)
	e.gap("B", nil, from, to)
	q := "?" + url.Values{"from": {now.Add(-5 * time.Hour).Format(time.RFC3339)}, "to": {now.Format(time.RFC3339)}}.Encode()
	_, _, raw := e.do("A", "GET", "/family/members/"+e.ids["B"]+"/history"+q, nil)
	var out historyOut
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatal(err)
	}
	if len(out.Visits) < 2 {
		t.Fatalf("visits: %+v", out.Visits)
	}
	for _, v := range out.Visits {
		if v.ArrivedAt.Before(to) && v.DepartedAt.After(from) {
			t.Errorf("visit %v - %v overlaps the pause", v.ArrivedAt, v.DepartedAt)
		}
	}
}

func TestSharingOffInOneCircleHidesOnlyThere(t *testing.T) {
	e := gapEnv(t)
	c1 := e.createCircle("A", "One", "B", "C")
	c2 := e.createCircle("A", "Two", "B", "D")
	now := time.Now().UTC().Truncate(time.Second)
	e.pointAt("B", now.Add(-3*time.Hour), 12)
	e.pointAt("B", now.Add(-time.Hour), 13)
	during := e.tripOf("B", now.Add(-3*time.Hour))
	e.gap("B", c1, now.Add(-4*time.Hour), now.Add(-2*time.Hour))

	for viewer, want := range map[string]string{"C": "13", "A": "12,13", "D": "12,13", "B": "12,13"} {
		if got := e.trailLats(viewer, "B"); got != want {
			t.Errorf("%s sees %s, want %s", viewer, got, want)
		}
		status := 200
		if viewer == "C" {
			status = 404
		}
		e.mustCode(viewer, "GET", "/trips/"+during, nil, status)
	}
	// Off in both: nobody else.
	e.gap("B", c2, now.Add(-4*time.Hour), now.Add(-2*time.Hour))
	if got := e.trailLats("A", "B"); got != "13" {
		t.Errorf("off in both circles: %s", got)
	}
}

// The endpoints record the intervals, end to end.
func TestPauseAndSharingSwitchAreRecorded(t *testing.T) {
	e := gapEnv(t)
	c := e.createCircle("A", "Record", "B")
	type gapRow struct{ open, running bool }
	gaps := func(user, kind string) (out []gapRow) {
		rows, err := e.pool.Query(context.Background(), `SELECT ended_at IS NULL, COALESCE(ended_at > now(), true) FROM sharing_gaps
			WHERE user_id = $1 AND (circle_id IS NULL) = $2 ORDER BY started_at`, e.ids[user], kind == "pause")
		if err != nil {
			t.Fatal(err)
		}
		defer rows.Close()
		for rows.Next() {
			var g gapRow
			if err := rows.Scan(&g.open, &g.running); err != nil {
				t.Fatal(err)
			}
			out = append(out, g)
		}
		return out
	}
	hour := func() time.Duration {
		var secs float64
		e.scan(&secs, `SELECT EXTRACT(EPOCH FROM (max(ended_at) - now()))::float8 FROM sharing_gaps WHERE user_id = $1 AND circle_id IS NULL`, e.ids["B"])
		return time.Duration(secs * float64(time.Second))
	}

	e.mustCode("B", "PUT", "/sharing/pause", map[string]any{"minutes": 60}, 200)
	if g := gaps("B", "pause"); len(g) != 1 || !g[0].running || hour() > time.Hour+time.Minute || hour() < 59*time.Minute {
		t.Fatalf("after pausing: %+v, ends in %v", g, hour())
	}
	e.mustCode("B", "PUT", "/sharing/pause", map[string]any{"minutes": 180}, 200) // longer: the same pause
	if g := gaps("B", "pause"); len(g) != 1 || hour() < 179*time.Minute {
		t.Fatalf("after extending: %+v, ends in %v", g, hour())
	}
	e.pointAt("B", time.Now(), 10)
	time.Sleep(20 * time.Millisecond)
	e.mustCode("B", "DELETE", "/sharing/pause", nil, 200)
	if g := gaps("B", "pause"); len(g) != 1 || g[0].running {
		t.Fatalf("after resuming: %+v", g)
	}
	time.Sleep(20 * time.Millisecond)
	e.pointAt("B", time.Now(), 40)
	if got := e.trailLats("A", "B"); got != "40" {
		t.Errorf("trail after resuming: %s", got)
	}

	// Run out by itself (C): the interval already ends at paused_until, nothing
	// has to run, and removing the stale row later changes nothing.
	e.exec(`INSERT INTO sharing_pauses (user_id, paused_until) VALUES ($1, now() - interval '1 hour')`, e.ids["C"])
	e.gap("C", nil, time.Now().Add(-2*time.Hour), time.Now().Add(-time.Hour))
	var before, after time.Time
	e.scan(&before, `SELECT ended_at FROM sharing_gaps WHERE user_id = $1`, e.ids["C"])
	e.mustCode("C", "PUT", "/sharing/pause", map[string]any{"minutes": 5}, 200) // a new pause, not a longer old one
	e.mustCode("C", "DELETE", "/sharing/pause", nil, 200)
	e.scan(&after, `SELECT min(ended_at) FROM sharing_gaps WHERE user_id = $1`, e.ids["C"])
	if g := gaps("C", "pause"); len(g) != 2 || !before.Equal(after) {
		t.Fatalf("expired pause was changed: %+v, %v -> %v", g, before, after)
	}

	// The switch of one circle.
	for i := 0; i < 2; i++ {
		e.mustCode("B", "PUT", "/circles/"+c+"/sharing", map[string]any{"enabled": false}, 200)
	}
	if g := gaps("B", "circle"); len(g) != 1 || !g[0].open {
		t.Fatalf("after switching off: %+v", g)
	}
	e.pointAt("B", time.Now(), 10)
	time.Sleep(20 * time.Millisecond)
	e.mustCode("B", "PUT", "/circles/"+c+"/sharing", map[string]any{"enabled": true}, 200)
	if g := gaps("B", "circle"); len(g) != 1 || g[0].open {
		t.Fatalf("after switching on: %+v", g)
	}
	if got := e.trailLats("A", "B"); got != "40" {
		t.Errorf("trail after switching back on: %s", got)
	}
	// The trail joins points that lie close together, so count the raw ones.
	var own int
	e.scan(&own, `SELECT count(*) FROM locations l JOIN devices d ON d.id = l.device_id WHERE d.user_id = $1`, e.ids["B"])
	if own != 3 {
		t.Errorf("points kept for the person: %d", own)
	}
	// Leaving drops the intervals: a return starts at the new join time.
	e.mustCode("B", "DELETE", "/circles/"+c+"/members/me", nil, 200)
	if g := gaps("B", "circle"); len(g) != 0 {
		t.Fatalf("after leaving: %+v", g)
	}
}

func TestServerAdminHistoryLeavesOutPauses(t *testing.T) {
	e := gapEnv(t)
	e.srv.AdminLocationAccess = true
	now := time.Now().UTC().Truncate(time.Second)
	for _, u := range []string{"P", "B"} {
		e.pointAt(u, now.Add(-3*time.Hour), 12)
		e.pointAt(u, now.Add(-time.Hour), 13)
		e.gap(u, nil, now.Add(-4*time.Hour), now.Add(-2*time.Hour))
	}
	q := url.Values{"from": {now.Add(-6 * time.Hour).Format(time.RFC3339)}, "to": {now.Format(time.RFC3339)}, "format": {"csv"}}.Encode()
	for user, wantPaused := range map[string]bool{"B": false, "P": true} { // P reads their own
		for _, path := range []string{"/history", "/history/export"} {
			code, _, raw := e.do("P", "GET", "/admin/members/"+e.ids[user]+path+"?"+q, nil)
			body := string(raw)
			has := func(lat string) bool {
				return strings.Contains(body, `"lat":`+lat) || strings.Contains(body, ","+lat+".000000,")
			}
			if code != 200 || !has("13") || has("12") != wantPaused {
				t.Errorf("%s of %s: %d %s", path, user, code, body)
			}
		}
	}
}

func TestCompletedDriveIsToldOnlyToItsReaders(t *testing.T) {
	e := gapEnv(t)
	c := e.createCircle("A", "Drives", "B", "C")
	now := time.Now().UTC().Truncate(time.Second)
	people := map[string]bool{e.ids["A"]: true, e.ids["C"]: true}
	told := func(from time.Time) map[string]bool {
		out, err := e.srv.readersOf(context.Background(), e.ids["B"], people, timeWindow{from, from.Add(10 * time.Minute)})
		if err != nil {
			t.Fatal(err)
		}
		return out
	}
	e.exec(`UPDATE circle_members SET joined_at = $3 WHERE circle_id = $1 AND user_id = $2`, c, e.ids["C"], now.Add(-25*time.Minute))
	if got := told(now.Add(-30 * time.Minute)); len(got) != 1 || !got[e.ids["A"]] {
		t.Errorf("drive from before C joined: %v", got)
	}
	if got := told(now.Add(-20 * time.Minute)); len(got) != 2 {
		t.Errorf("shared drive: %v", got)
	}
	e.gap("B", nil, now.Add(-15*time.Minute), now.Add(-14*time.Minute))
	if got := told(now.Add(-20 * time.Minute)); len(got) != 0 {
		t.Errorf("drive that overlaps a pause: %v", got)
	}
}

func TestPlaceLeftDuringAPauseIsNotTold(t *testing.T) {
	e := gapEnv(t)
	fam := e.scopeFamily("A", "B")
	place := e.familyPlace(fam, "Clinic", "B")
	now := time.Now()
	e.exec(`UPDATE geofence_events SET ts = $2 WHERE place_id = $1`, place, now.Add(-4*time.Hour))
	e.exec(`INSERT INTO geofence_events (geofence_id, user_id, place_id, event_type, ts)
		SELECT geofence_id, user_id, place_id, 'exit', $2::timestamptz FROM geofence_events WHERE place_id = $1`, place, now.Add(-2*time.Hour))
	state := func(viewer string) string {
		m, err := e.srv.placePresence(context.Background(), e.ids[viewer], []string{e.ids["B"]})
		if err != nil {
			t.Fatal(err)
		}
		if p := m[e.ids["B"]]; p != nil {
			return p.State
		}
		return ""
	}
	if got := state("A"); got != "left" {
		t.Fatalf("control: %q", got)
	}
	e.gap("B", nil, now.Add(-3*time.Hour), now.Add(-time.Hour))
	if a, b := state("A"), state("B"); a != "" || b != "left" {
		t.Errorf("relative reads %q, the person %q", a, b)
	}
}

// ---- other data with a join-time or membership rule ----

func TestCrashListFollowsJoinTimesAndPauses(t *testing.T) {
	e := gapEnv(t)
	e.rt.Get("/crashes", e.srv.ListCrashes)
	if err := e.srv.EnsureCrashSchema(context.Background()); err != nil {
		t.Fatal(err)
	}
	c := e.createCircle("A", "Crash", "B")
	crash := func(ago string, resolved bool) {
		e.exec(`INSERT INTO crash_events (user_id, occurred_at, lat, lon, brake_mps2, speed_before_mps, status, resolved_at)
			VALUES ($1, now() - $2::interval, 44, 5, 9, 20, CASE WHEN $3 THEN 'ok' ELSE 'possible' END, CASE WHEN $3 THEN now() END)`, e.ids["B"], ago, resolved)
	}
	list := func(viewer string) int {
		_, m, raw := e.do(viewer, "GET", "/crashes", nil)
		l, ok := m["crashes"].([]any)
		if !ok {
			t.Fatalf("crashes: %s", raw)
		}
		for _, x := range l {
			if x.(map[string]any)["lat"] == nil {
				t.Errorf("listed without its position: %v", x)
			}
		}
		return len(l)
	}
	crash("10 days", true)
	crash("3 hours", true)
	if n := list("A"); n != 2 {
		t.Fatalf("control: %d", n)
	}
	for _, late := range []string{"A", "B"} { // either side joined later
		e.exec(`UPDATE circle_members SET joined_at = now() - interval '1 day' WHERE circle_id = $1 AND user_id = $2`, c, e.ids[late])
		if n := list("A"); n != 1 {
			t.Errorf("%s joined later: %d", late, n)
		}
		e.backdateJoins(c)
	}
	now := time.Now()
	e.gap("B", nil, now.Add(-4*time.Hour), now.Add(-time.Hour))
	if n := list("A"); n != 1 {
		t.Errorf("closed report from a pause: %d", n)
	}
	crash("2 hours", false) // nobody answered yet: the circle must hear of it
	if n := list("A"); n != 2 {
		t.Errorf("open report from a pause: %d", n)
	}
	if n := list("B"); n != 3 {
		t.Errorf("own reports: %d", n)
	}
}

func TestNewMembersReadChatFromTheirJoinOn(t *testing.T) {
	e := gapEnv(t)
	e.rt.Get("/circles/{id}/chat", e.srv.ListChatMessages)
	e.rt.Get("/circles/{id}/chat/{msgId}/photo", e.srv.GetChatPhoto)
	e.rt.Get("/chat/unread", e.srv.ChatUnread)
	c := e.createCircle("A", "Chat", "B", "C")
	post := func(body, ago string) string {
		var id string
		e.scan(&id, `INSERT INTO chat_messages (circle_id, sender_id, body, image_data, image_content_type, created_at)
			VALUES ($1,$2,$3,'\x01','image/png', now() - $4::interval) RETURNING id::text`, c, e.ids["A"], body, ago)
		return id
	}
	old, recent := post("before", "3 hours"), post("after", "1 hour")
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '2 hours' WHERE circle_id = $1 AND user_id = $2`, c, e.ids["B"])
	for user, want := range map[string]int{"B": 1, "C": 2} {
		for _, q := range []string{"", "?after=0", "?limit=1"} {
			m := e.mustCode(user, "GET", "/circles/"+c+"/chat"+q, nil, 200)
			n := len(m["messages"].([]any))
			if q == "?limit=1" {
				if (m["next_before"] != nil) != (want == 2) {
					t.Errorf("%s: next page %v", user, m["next_before"])
				}
			} else if n != want {
				t.Errorf("%s%s: %d messages, want %d", user, q, n, want)
			}
		}
		if n := e.mustCode(user, "GET", "/chat/unread", nil, 200)["circles"].(map[string]any)[c]; n != float64(want) {
			t.Errorf("%s unread: %v, want %d", user, n, want)
		}
	}
	e.mustCode("B", "GET", "/circles/"+c+"/chat/"+old+"/photo", nil, 404)
	e.mustCode("B", "GET", "/circles/"+c+"/chat/"+recent+"/photo", nil, 200)
	e.mustCode("C", "GET", "/circles/"+c+"/chat/"+old+"/photo", nil, 200)
}

func TestChildAccountCannotLeaveItsFamily(t *testing.T) {
	e := gapEnv(t)
	fam := e.scopeFamily("A", "B", "C")
	e.exec(`UPDATE users SET role = 'admin' WHERE id = $1`, e.ids["A"])
	e.exec(`UPDATE users SET role = 'child' WHERE id = ANY($1::uuid[])`, []string{e.ids["B"], e.ids["C"]})
	other := e.createCircle("D", "Friends", "B")
	role := func(u string) (r string) {
		e.scan(&r, `SELECT role || ':' || COALESCE(family_id::text, '') FROM users WHERE id = $1`, e.ids[u])
		return r
	}
	for _, try := range [][2]string{{"POST", "/family/leave"}, {"DELETE", "/circles/" + fam + "/members/me"}, {"DELETE", "/circles/" + fam + "/members/" + e.ids["B"]}} {
		if m := e.mustCode("B", try[0], try[1], nil, 403); !strings.Contains(m["error"].(string), "family admin") {
			t.Errorf("%v: %v", try, m)
		}
		if got := role("B"); got != "child:"+fam {
			t.Fatalf("%v: account is now %s", try, got)
		}
	}
	e.mustCode("B", "DELETE", "/circles/"+other+"/members/me", nil, 200) // not the family
	if got := role("B"); got != "child:"+fam {
		t.Errorf("left another circle: %s", got)
	}
	e.mustCode("A", "DELETE", "/circles/"+fam+"/members/"+e.ids["B"], nil, 200)
	if got := role("B"); got != "member:" {
		t.Errorf("removed by the admin: %s", got)
	}
	// Nobody left to ask.
	e.exec(`UPDATE users SET role = 'member' WHERE id = $1`, e.ids["A"])
	e.mustCode("C", "POST", "/family/leave", nil, 200)
}

func TestFinishedAlertsKeepTheirPositionFromOthers(t *testing.T) {
	e := gapEnv(t)
	e.rt.Get("/alerts", e.srv.ListAlerts)
	e.rt.Get("/alerts/{id}", e.srv.GetAlert)
	fam := e.scopeFamily("A", "B", "C")
	e.exec(`UPDATE users SET role = 'admin' WHERE id = $1`, e.ids["A"])
	sos := func(status, ago string) string {
		var id string
		e.scan(&id, `INSERT INTO alerts (user_id, family_id, type, status, lat, lon, share_token, created_at)
			VALUES ($1,$2,'sos',$3,44,5,gen_random_uuid()::text, now() - $4::interval) RETURNING id::text`, e.ids["B"], fam, status, ago)
		return id
	}
	done, open, forgotten := sos("resolved", "1 hour"), sos("active", "10 minutes"), sos("active", "3 days")
	lat := func(user, id string) any { return e.mustCode(user, "GET", "/alerts/"+id, nil, 200)["lat"] }
	if got := lat("A", done); got != nil {
		t.Errorf("finished alert shows %v to the admin", got)
	}
	if got := lat("B", done); got != 44.0 {
		t.Errorf("finished alert shows %v to its sender", got)
	}
	for _, id := range []string{open, forgotten} {
		if got := lat("A", id); got != 44.0 {
			t.Errorf("active alert shows %v to the admin", got)
		}
	}
	listed := func(user string) map[string]bool {
		out := map[string]bool{}
		for _, a := range e.mustCode(user, "GET", "/alerts", nil, 200)["alerts"].([]any) {
			out[a.(map[string]any)["id"].(string)] = true
		}
		return out
	}
	if l := listed("C"); len(l) != 3 {
		t.Fatalf("relatives' list: %v", l)
	}
	e.mustCode("B", "POST", "/family/leave", nil, 200)
	e.mustCode("A", "GET", "/alerts/"+done, nil, 404)
	e.mustCode("A", "GET", "/alerts/"+forgotten, nil, 404)
	// Someone who still needs help is not dropped by leaving.
	if got := lat("A", open); got != 44.0 {
		t.Errorf("active alert after the sender left: %v", got)
	}
	for _, u := range []string{"A", "C"} {
		if l := listed(u); len(l) != 1 || !l[open] {
			t.Errorf("%s lists %v after the sender left", u, l)
		}
	}
}

func TestLocationRequestRespectsAPauseInTheFamily(t *testing.T) {
	e := gapEnv(t)
	fam := e.scopeFamily("A", "B")
	ask := func(want int) {
		t.Helper()
		e.mustCode("A", "POST", "/family/members/"+e.ids["B"]+"/location-request", nil, want)
	}
	ask(409) // allowed; the test phone has no push channel
	e.mustCode("B", "PUT", "/sharing/pause", map[string]any{"minutes": 60}, 200)
	ask(404)
	e.mustCode("B", "DELETE", "/sharing/pause", nil, 200)
	ask(409)
	e.mustCode("B", "PUT", "/circles/"+fam+"/sharing", map[string]any{"enabled": false}, 200)
	ask(404)
	// An open call for help shares in any case.
	e.exec(`INSERT INTO alerts (user_id, family_id, type, share_token) VALUES ($1,$2,'sos',gen_random_uuid()::text)`, e.ids["B"], fam)
	ask(409)
	e.exec(`UPDATE alerts SET status = 'resolved' WHERE user_id = $1`, e.ids["B"])
	ask(404)
}

func TestAdminActivityLeavesOutPausedArrivals(t *testing.T) {
	e := gapEnv(t)
	e.srv.AdminLocationAccess = true
	e.rt.Get("/admin/activity", e.srv.AdminActivityFeed)
	fam := e.scopeFamily("A", "B")
	place := e.familyPlace(fam, "Clinic", "B")
	now := time.Now()
	e.exec(`UPDATE geofence_events SET ts = $2 WHERE place_id = $1`, place, now.Add(-2*time.Hour))
	seen := func(user string) int {
		return len(e.mustCode(user, "GET", "/admin/activity?type=arrival&family_id="+fam, nil, 200)["events"].([]any))
	}
	if n := seen("A"); n != 1 {
		t.Fatalf("control: %d", n)
	}
	e.gap("B", nil, now.Add(-3*time.Hour), now.Add(-time.Hour))
	if others, own := seen("A"), seen("B"); others != 0 || own != 1 {
		t.Errorf("arrivals from a pause: %d for others, %d for the person", others, own)
	}
}

func TestCheckinsAndBubblesEndWithTheLastSharedCircle(t *testing.T) {
	e := gapEnv(t)
	e.rt.Get("/checkins", e.srv.ListCheckins)
	e.rt.Get("/bubbles", e.srv.ListBubbles)
	c := e.createCircle("A", "Ends", "B")
	var id string
	e.scan(&id, `INSERT INTO checkins (user_id, lat, lon, expires_at) VALUES ($1, 44, 5, now() + interval '1 day') RETURNING id::text`, e.ids["B"])
	e.exec(`INSERT INTO checkin_recipients (checkin_id, user_id) VALUES ($1,$2)`, id, e.ids["A"])
	e.exec(`INSERT INTO bubbles (circle_id, creator_id, subject_id, lat, lon, radius_m, notify_reenter, expires_at)
		VALUES ($1,$2,$3,44,5,100,false, now() + interval '1 hour')`, c, e.ids["A"], e.ids["B"])
	count := func(user, path, key string) int {
		return len(e.mustCode(user, "GET", path, nil, 200)[key].([]any))
	}
	check := func(what string, want int) {
		t.Helper()
		if got := count("A", "/checkins", "checkins"); got != want {
			t.Errorf("%s: received check-ins %d, want %d", what, got, want)
		}
		if got := count("A", "/bubbles", "bubbles"); got != want {
			t.Errorf("%s: bubbles %d, want %d", what, got, want)
		}
		if got := count("B", "/bubbles", "about_me"); got != want {
			t.Errorf("%s: bubbles about me %d, want %d", what, got, want)
		}
	}
	check("together", 1)
	// Not through a cascade of the circle: membership is what counts.
	e.exec(`DELETE FROM circle_members WHERE circle_id = $1 AND user_id = $2`, c, e.ids["B"])
	check("removed", 0)
	if got := count("B", "/checkins?direction=sent", "checkins"); got != 1 {
		t.Errorf("own sent check-ins: %d", got)
	}
}

// The encrypted chat follows the same rule, to the minute; other items do not.
func TestNewMembersReceiveSealedChatFromTheirJoinOn(t *testing.T) {
	e := newChanEnv(t)
	e.route("GET", "/chat/unread", e.srv.ChatUnread)
	e.route("GET", "/circles/{id}/e2ee/blobs/{blobId}", e.srv.E2EEGetBlob)
	var blobs []string
	for i, ago := range []string{"3 hours", "1 hour"} {
		for j, purpose := range []string{"chat", "place"} {
			e.exec(`INSERT INTO e2ee_items (circle_id, device_id, seq, purpose, epoch, size_bucket, ciphertext, received_at)
				VALUES ($1,$2,$3,$4,1,256,'\x01', date_trunc('minute', now() - $5::interval))`, e.circle, e.a.id, 1000+2*i+j, purpose, ago)
		}
		var id string
		e.scan(&id, `INSERT INTO e2ee_blobs (circle_id, uploader_id, size_bytes, data, created_at, expires_at)
			VALUES ($1,$2,1,'\x01', date_trunc('minute', now() - $3::interval), now() + interval '1 day') RETURNING id::text`, e.circle, e.ids["A"], ago)
		blobs = append(blobs, id)
	}
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '2 hours' WHERE circle_id = $1 AND user_id = $2`, e.circle, e.ids["B"])
	for user, want := range map[string]int{"B": 1, "C": 2} {
		for purpose, n := range map[string]int{"chat": want, "place": 2} {
			m := e.mustCode(user, "GET", "/circles/"+e.circle+"/e2ee/items?purpose="+purpose, nil, 200)
			if got := len(m["items"].([]any)); got != n {
				t.Errorf("%s receives %d %s items, want %d", user, got, purpose, n)
			}
		}
		if n := e.mustCode(user, "GET", "/chat/unread", nil, 200)["circles"].(map[string]any)[e.circle]; n != float64(want) {
			t.Errorf("%s unread: %v, want %d", user, n, want)
		}
		status := 200
		if want == 1 {
			status = 404
		}
		e.mustCode(user, "GET", "/circles/"+e.circle+"/e2ee/blobs/"+blobs[0], nil, status)
		e.mustCode(user, "GET", "/circles/"+e.circle+"/e2ee/blobs/"+blobs[1], nil, 200)
	}
}

// Naming a key of kind "server" never widens what is returned past the reader's
// join time, in a circle where such a key still reads the phones' line.
func TestNamingAServerKeyKeepsTheJoinTime(t *testing.T) {
	e := newChanEnv(t)
	for i, ago := range []string{"3 hours", "1 hour"} {
		e.exec(`INSERT INTO e2ee_items (circle_id, device_id, seq, purpose, epoch, size_bucket, ciphertext, received_at)
			VALUES ($1,$2,$3,'history',1,256,'\x01', date_trunc('minute', now() - $4::interval))`, e.circle, e.a.id, 2000+i, ago)
	}
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '2 hours' WHERE circle_id = $1 AND user_id = $2`, e.circle, e.ids["B"])
	e.exec(`UPDATE circles SET server_legacy_ck = TRUE WHERE id = $1`, e.circle)
	// B's second key, of kind "server", vouched for by B's own phone.
	srv := newTDev(t, e.ids["B"])
	e.exec(`INSERT INTO device_keys (device_id, user_id, ed25519_pub, x25519_pub, fingerprint, signature, kind,
			registered_by_device_id, registered_by_pub, registration_action, registration_signature, initial, label, can_upload, caps)
		SELECT $1, user_id, $2, $3, $4, signature, 'server', device_id, ed25519_pub, registration_action,
			registration_signature, FALSE, label, FALSE, caps FROM device_keys WHERE device_id = $5`,
		srv.id, []byte(srv.ed), srv.x, e2ee.FingerprintHex(srv.fp), e.b.id)
	for _, q := range []string{"", "&as_device=" + srv.id} {
		m := e.mustCode("B", "GET", "/circles/"+e.circle+"/e2ee/items?purpose=history"+q, nil, 200)
		if got := len(m["items"].([]any)); got != 1 {
			t.Errorf("B receives %d items with %q, want only the one sent after joining", got, q)
		}
	}
}

// Alerts about a family-wide place go to relatives the person shares with, now
// and at the time of the event.
func TestFamilyPlaceAlertsFollowSharing(t *testing.T) {
	ae := newAlertCircleEnv(t)
	e := ae.circleEnv
	e.rt.Put("/sharing/pause", e.srv.SetSharingPause)
	e.rt.Delete("/sharing/pause", e.srv.ClearSharingPause)
	fam := e.scopeFamily("A", "B")
	ae.devices("A")
	place := e.familyPlace(fam, "Clinic", "B")
	ctx := context.Background()
	alerts := func(ago time.Duration) (n int) {
		t.Helper()
		var id string
		e.scan(&id, `INSERT INTO geofence_events (geofence_id, user_id, place_id, event_type, ts)
			SELECT id, $2, $1, 'exit', $3::timestamptz FROM geofences WHERE place_id = $1 RETURNING id::text`, place, e.ids["B"], time.Now().Add(-ago))
		tx, err := e.pool.Begin(ctx)
		if err != nil {
			t.Fatal(err)
		}
		if err := e.srv.createEventDeviceRows(ctx, tx, id, e.ids["B"], fam, "exit"); err != nil {
			t.Fatal(err)
		}
		if err := tx.Commit(ctx); err != nil {
			t.Fatal(err)
		}
		e.scan(&n, `SELECT count(*) FROM geofence_event_devices WHERE event_id = $1`, id)
		return n
	}
	if n := alerts(0); n != 1 {
		t.Fatalf("control: %d", n)
	}
	e.mustCode("B", "PUT", "/sharing/pause", map[string]any{"minutes": 60}, 200)
	if n := alerts(0); n != 0 {
		t.Errorf("while paused: %d", n)
	}
	e.mustCode("B", "DELETE", "/sharing/pause", nil, 200)
	if n := alerts(-time.Second); n != 1 {
		t.Errorf("after resuming: %d", n)
	}
	now := time.Now()
	e.gap("B", nil, now.Add(-20*time.Minute), now.Add(-10*time.Minute))
	e.gap("B", fam, now.Add(-40*time.Minute), now.Add(-30*time.Minute))
	for ago, want := range map[time.Duration]int{15 * time.Minute: 0, 35 * time.Minute: 0, 25 * time.Minute: 1} {
		if n := alerts(ago); n != want {
			t.Errorf("event %v ago: %d, want %d", ago, n, want)
		}
	}
	e.mustCode("B", "PUT", "/circles/"+fam+"/sharing", map[string]any{"enabled": false}, 200)
	if n := alerts(0); n != 0 {
		t.Errorf("while sharing is off: %d", n)
	}
}

func TestPlacePresenceTellsNoHiddenMoment(t *testing.T) {
	e := gapEnv(t)
	fam := e.scopeFamily("A", "B")
	place := e.familyPlace(fam, "Clinic", "B")
	now := time.Now().UTC().Truncate(time.Second)
	arrived := now.Add(-2 * time.Hour)
	e.exec(`UPDATE geofence_events SET ts = $2 WHERE place_id = $1`, place, arrived)
	since := func(viewer string) (string, time.Time) {
		m, err := e.srv.placePresence(context.Background(), e.ids[viewer], []string{e.ids["B"]})
		if err != nil {
			t.Fatal(err)
		}
		if p := m[e.ids["B"]]; p != nil {
			return p.State, p.Since
		}
		return "", time.Time{}
	}
	if s, at := since("A"); s != "at" || !at.Equal(arrived) {
		t.Fatalf("control: %s %v", s, at)
	}
	resumed := now.Add(-time.Hour)
	e.gap("B", nil, now.Add(-3*time.Hour), resumed)
	if s, at := since("A"); s != "at" || !at.Equal(resumed) {
		t.Errorf("arrived while paused: %s since %v, want %v", s, at, resumed)
	}
	if s, at := since("B"); s != "at" || !at.Equal(arrived) {
		t.Errorf("own presence: %s since %v", s, at)
	}
	// A departure while sharing was off in the family's circle.
	e.exec(`UPDATE geofence_events SET event_type = 'exit', ts = $2 WHERE place_id = $1`, place, now.Add(-30*time.Minute))
	if s, _ := since("A"); s != "left" {
		t.Fatalf("control: %q", s)
	}
	e.gap("B", fam, now.Add(-40*time.Minute), now.Add(-20*time.Minute))
	if s, _ := since("A"); s != "" {
		t.Errorf("left while sharing was off: %q", s)
	}
}

func TestDawarichMainAccountGetsNoPauses(t *testing.T) {
	e := gapEnv(t)
	now := time.Now().UTC().Truncate(time.Second)
	if err := e.srv.EnsureDawarichSchema(context.Background()); err != nil {
		t.Fatal(err)
	}
	e.pointAt("B", now.Add(-3*time.Hour), 12)
	e.pointAt("B", now.Add(-time.Hour), 13)
	e.gap("B", nil, now.Add(-4*time.Hour), now.Add(-2*time.Hour))
	sent := func(tgt dawarichTarget) (n int) {
		tgt.Key, tgt.Since = "k", now.Add(-5*time.Hour)
		pts, err := e.srv.nextDawarichBatch(context.Background(), tgt)
		if err != nil {
			t.Fatal(err)
		}
		for _, p := range pts {
			var uid string
			e.scan(&uid, `SELECT user_id::text FROM devices WHERE id = $1`, p.deviceID)
			if uid == e.ids["B"] {
				n++
			}
		}
		return n
	}
	if n := sent(dawarichTarget{}); n != 1 {
		t.Errorf("main account: %d points, want 1", n)
	}
	if n := sent(dawarichTarget{UserID: e.ids["B"]}); n != 2 {
		t.Errorf("own account: %d points, want 2", n)
	}
}

func TestChatEditsReachOnlyReadersOfTheMessage(t *testing.T) {
	ae := newAlertCircleEnv(t)
	e := ae.circleEnv
	e.rt.Patch("/circles/{id}/chat/{msgId}", e.srv.EditChatMessage)
	c := e.createCircle("A", "Edits", "B", "C")
	for _, u := range []string{"A", "B", "C"} {
		ae.connect(u, c)
	}
	var id string
	e.scan(&id, `INSERT INTO chat_messages (circle_id, sender_id, body, created_at) VALUES ($1,$2,'old', now() - interval '3 hours') RETURNING id::text`, c, e.ids["A"])
	edit := func(want map[string]int) {
		t.Helper()
		e.mustCode("A", "PATCH", "/circles/"+c+"/chat/"+id, map[string]string{"body": "new"}, 200)
		for u, n := range want {
			if got := len(ae.frames(u, "chat_edit")); got != n {
				t.Errorf("%s got %d edits, want %d", u, got, n)
			}
		}
	}
	edit(map[string]int{"A": 1, "B": 1, "C": 1})
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '1 hour' WHERE circle_id = $1 AND user_id = $2`, c, e.ids["B"])
	edit(map[string]int{"A": 1, "B": 0, "C": 1})
}

// A new member of a Private circle is handed no older trail, trips or drives,
// but still each phone's last position, the places and a possible open SOS.
func TestNewMembersReceiveSealedDataFromTheirJoinOn(t *testing.T) {
	e := newChanEnv(t)
	add := func(d *tdev, seq int, purpose, ago string) {
		e.exec(`INSERT INTO e2ee_items (circle_id, device_id, seq, purpose, epoch, size_bucket, ciphertext, received_at)
			VALUES ($1,$2,$3,$4,1,256,'\x01', date_trunc('minute', now() - $5::interval))`, e.circle, d.id, seq, purpose, ago)
	}
	seq := 1000
	for _, purpose := range []string{"history", "trip", "drive", "week", "event", "fix", "place"} {
		for _, ago := range []string{"4 hours", "3 hours", "1 hour"} {
			seq++
			add(e.a, seq, purpose, ago)
		}
	}
	add(e.c, 1, "fix", "4 hours")
	add(e.c, 2, "fix", "3 hours") // the last position of a phone that has been quiet since
	add(e.a, 2001, "checkin", "3 hours")
	add(e.a, 2002, "checkin", "3 days")
	add(e.b, 1, "history", "3 hours") // their own
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '2 hours' WHERE circle_id = $1 AND user_id = $2`, e.circle, e.ids["B"])
	for user, want := range map[string]map[string]int{
		"B": {"history": 2, "trip": 1, "drive": 1, "week": 1, "event": 1, "fix": 2, "place": 3, "checkin": 1},
		"C": {"history": 4, "trip": 3, "drive": 3, "week": 3, "event": 3, "fix": 5, "place": 3, "checkin": 2},
	} {
		for purpose, n := range want {
			m := e.mustCode(user, "GET", "/circles/"+e.circle+"/e2ee/items?purpose="+purpose, nil, 200)
			if got := len(m["items"].([]any)); got != n {
				t.Errorf("%s receives %d %s items, want %d", user, got, purpose, n)
			}
		}
	}
}

// A pause or a circle switched off hides the location, never a call for help.
func TestAlertsReachTheCircleWhilePaused(t *testing.T) {
	ae := newAlertCircleEnv(t)
	e := ae.circleEnv
	e.rt.Put("/sharing/pause", e.srv.SetSharingPause)
	fam := e.scopeFamily("A", "B")
	c := e.createCircle("A", "Friends", "C")
	ae.devices("B", "C")
	ae.connect("B", fam)
	ae.connect("C", c)
	e.mustCode("A", "PUT", "/sharing/pause", map[string]any{"minutes": 60}, 200)
	e.mustCode("A", "PUT", "/circles/"+c+"/sharing", map[string]any{"enabled": false}, 200)
	for i, kind := range []string{"sos", "help", "check-in"} {
		m := e.mustCode("A", "POST", "/alerts/"+kind, map[string]any{"lat": 44.0, "lon": 5.0}, 201)
		ae.waitFanouts(i + 1)
		id := m["id"].(string)
		for _, u := range []string{"B", "C"} {
			if n := ae.pushedTo()[u]; n != i+1 {
				t.Errorf("%s: %s has %d pushes, want %d", kind, u, n, i+1)
			}
			if f := ae.frames(u, "alert"); len(f) != 1 || f[0]["lat"] != 44.0 {
				t.Errorf("%s: %s live frames %v", kind, u, f)
			}
			if a, ok := ae.list(u)[id]; !ok || a.Lat == nil {
				t.Errorf("%s: %s lists %+v", kind, u, a)
			}
		}
	}
}

// The migration covers what is in force when a server is updated, and running
// it twice changes nothing.
func TestSharingGapsMigrationOnExistingData(t *testing.T) {
	e := gapEnv(t)
	c := e.createCircle("A", "Upgrade", "B", "C")
	e.exec(`UPDATE circle_members SET sharing_enabled = false WHERE circle_id = $1 AND user_id = $2`, c, e.ids["B"])
	e.exec(`INSERT INTO sharing_pauses (user_id, paused_until, created_at) VALUES ($1, now() + interval '1 hour', now() - interval '2 hours')`, e.ids["C"])
	e.exec(`INSERT INTO sharing_pauses (user_id, paused_until, created_at) VALUES ($1, now() - interval '1 hour', now() - interval '2 hours')`, e.ids["A"])
	mine := []string{e.ids["A"], e.ids["B"], e.ids["C"]}
	e.exec(`DELETE FROM sharing_gaps WHERE user_id = ANY($1::uuid[])`, mine) // as before the update
	up, err := os.ReadFile("../db/migrations/000434_sharing_gaps.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	for run := 1; run <= 2; run++ {
		if _, err := e.pool.Exec(context.Background(), string(up)); err != nil {
			t.Fatal(err)
		}
		var off, paused, all int
		e.scan(&off, `SELECT count(*) FROM sharing_gaps g JOIN circle_members m USING (user_id, circle_id)
			WHERE g.user_id = $1 AND g.ended_at IS NULL AND g.started_at = m.joined_at`, e.ids["B"])
		e.scan(&paused, `SELECT count(*) FROM sharing_gaps WHERE user_id = $1 AND circle_id IS NULL
			AND started_at < now() - interval '110 minutes' AND ended_at > now()`, e.ids["C"])
		e.scan(&all, `SELECT count(*) FROM sharing_gaps WHERE user_id = ANY($1::uuid[])`, mine)
		if off != 1 || paused != 1 || all != 2 {
			t.Errorf("run %d: %d switched off, %d paused, %d in all", run, off, paused, all)
		}
	}
}
