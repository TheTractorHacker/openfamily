package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strconv"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/sms"
)

// Reads that used to follow the legacy family (users.family_id, NULL for people
// who joined by a circle invite) now follow live circles. Need
// TEST_DATABASE_URL.

func (e *circleEnv) exec(sql string, args ...any) {
	e.t.Helper()
	if _, err := e.pool.Exec(context.Background(), sql, args...); err != nil {
		e.t.Fatalf("%s: %v", sql, err)
	}
}

func (e *circleEnv) scan(dst any, sql string, args ...any) {
	e.t.Helper()
	if err := e.pool.QueryRow(context.Background(), sql, args...).Scan(dst); err != nil {
		e.t.Fatalf("%s: %v", sql, err)
	}
}

// scopeFamily creates a family (and so its circle) with the given members.
func (e *circleEnv) scopeFamily(members ...string) string {
	e.t.Helper()
	var fam string
	e.scan(&fam, `INSERT INTO families (name) VALUES ('scope-' || gen_random_uuid()::text) RETURNING id::text`)
	e.t.Cleanup(func() {
		bg := context.Background()
		for _, q := range []string{
			`DELETE FROM places WHERE family_id = $1`, `DELETE FROM alerts WHERE family_id = $1`,
			`UPDATE users SET family_id = NULL WHERE family_id = $1`,
			`DELETE FROM circles WHERE id = $1`, `DELETE FROM families WHERE id = $1`,
		} {
			_, _ = e.pool.Exec(bg, q, fam)
		}
	})
	for _, m := range members {
		e.exec(`UPDATE users SET family_id = $2 WHERE id = $1`, e.ids[m], fam)
	}
	e.backdateJoins(fam)
	return fam
}

func (e *circleEnv) addMember(circle, user string) {
	e.t.Helper()
	e.exec(`INSERT INTO circle_members (circle_id, user_id, role, joined_at) VALUES ($1,$2,'member', now() - interval '200 days')`, circle, e.ids[user])
}

// sos stores an SOS with a position the way postAlert does and queues it.
func (e *haEnv) sos(user string, family any, status string, ago time.Duration) {
	e.t.Helper()
	var id string
	e.scan(&id, `INSERT INTO alerts (user_id, family_id, type, status, lat, lon, share_token, created_at)
		VALUES ($1,$2,'sos',$3,44.4444,5.5555,gen_random_uuid()::text, now() - $4::interval) RETURNING id::text`,
		e.ids[user], family, status, pgSeconds(ago))
	e.srv.haInsertEvent(context.Background(), "sos", e.ids[user], "sos:"+id, id, "", "", time.Now().Add(-ago), nil)
}

func (e *haEnv) head() int64 {
	var n int64
	e.scan(&n, `SELECT COALESCE(max(id), 0) FROM ha_events`)
	return n
}

// eventsOf polls and returns the events of one member after the given id.
func (e *haEnv) eventsOf(tok string, after int64, user string) []map[string]any {
	e.t.Helper()
	out := []map[string]any{}
	code, m, raw := e.get(tok, "/integrations/ha/v1/events?limit=100&after="+strconv.FormatInt(after, 10))
	if code != 200 {
		e.t.Fatalf("events: %d %s", code, raw)
	}
	for _, x := range m["events"].([]any) {
		ev := x.(map[string]any)
		if ev["member"].(map[string]any)["id"] == e.ids[user] {
			out = append(out, ev)
		}
	}
	return out
}

func TestHASOSFollowsCirclesNotTheLegacyFamily(t *testing.T) {
	for _, name := range []string{"sender without a family", "sender from another family"} {
		t.Run(name, func(t *testing.T) {
			e := newHAEnv(t)
			c1 := e.createCircle("A", "Token circle", "B", "D")
			c2 := e.createCircle("C", "Elsewhere", "D")
			var fam any
			if name == "sender from another family" {
				fam = e.scopeFamily("B")
			}
			owner, _ := e.mint("A", []string{c1}, "events", "presence", "location")
			noLoc, _ := e.mint("A", []string{c1}, "events", "presence")
			outsider, _ := e.mint("C", []string{c2}, "events", "presence", "location")
			// D shares c1 with the sender, but this token covers only c2.
			otherCircle, _ := e.mint("D", []string{c2}, "events", "presence", "location")
			after := e.head()
			e.sos("B", fam, "active", time.Minute)

			evs := e.eventsOf(owner, after, "B")
			if len(evs) != 1 || evs[0]["type"] != "sos" || evs[0]["location"].(map[string]any)["lat"] != 44.4444 {
				t.Fatalf("SOS event: %v", evs)
			}
			if evs = e.eventsOf(noLoc, after, "B"); len(evs) != 1 || evs[0]["location"].(map[string]any)["reason"] != "scope" {
				t.Fatalf("without the location scope: %v", evs)
			}
			_, m, _ := e.get(owner, "/integrations/ha/v1/members")
			if b := memberByID(m, e.ids["B"]); b["sos_active"] != true {
				t.Fatalf("sos_active: %v", b)
			}
			if d := memberByID(m, e.ids["D"]); d["sos_active"] != false {
				t.Fatalf("sos_active of somebody else: %v", d)
			}
			for who, tok := range map[string]string{"outsider": outsider, "token of another circle": otherCircle} {
				if evs := e.eventsOf(tok, after, "B"); len(evs) != 0 {
					t.Errorf("%s sees the SOS: %v", who, evs)
				}
				if _, m, _ := e.get(tok, "/integrations/ha/v1/members"); memberByID(m, e.ids["B"]) != nil {
					t.Errorf("%s lists the sender", who)
				}
			}

			// Sharing off in the token's circle: the SOS stays, the position goes,
			// even though A and B also share a circle the token does not cover.
			e.createCircle("A", "Not on the token", "B")
			e.exec(`UPDATE circle_members SET sharing_enabled = false WHERE circle_id = $1 AND user_id = $2`, c1, e.ids["B"])
			evs = e.eventsOf(owner, after, "B")
			if len(evs) != 1 {
				t.Fatalf("SOS with sharing off: %v", evs)
			}
			if loc := evs[0]["location"].(map[string]any); loc["reason"] != haStateSharingOff || loc["lat"] != nil {
				t.Fatalf("position with sharing off: %v", loc)
			}

			// Out of the circle: nothing at all.
			e.exec(`DELETE FROM circle_members WHERE circle_id = $1 AND user_id = $2`, c1, e.ids["B"])
			if evs := e.eventsOf(owner, after, "B"); len(evs) != 0 {
				t.Fatalf("SOS after the sender left: %v", evs)
			}
		})
	}
}

func TestHAWebhookDeliversSOSFromCircleOnlySender(t *testing.T) {
	haLoopbackForTests.Store(true)
	t.Cleanup(func() { haLoopbackForTests.Store(false) })
	e := newHAEnv(t)
	c1 := e.createCircle("A", "Hook", "B")
	c2 := e.createCircle("C", "Other hook", "D")
	var mu sync.Mutex
	got := map[string][]string{}
	recv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		b, _ := io.ReadAll(r.Body)
		mu.Lock()
		got[r.URL.Path] = append(got[r.URL.Path], string(b))
		mu.Unlock()
	}))
	t.Cleanup(recv.Close)
	for user, c := range map[string]string{"A": c1, "C": c2} {
		_, id := e.mint(user, []string{c}, "events")
		e.exec(`UPDATE users SET platform_admin = true WHERE id = $1`, e.ids[user])
		e.exec(`UPDATE ha_integrations SET webhook_url = $2, webhook_secret = 's', webhook_allow_private = true, webhook_cursor = $3 WHERE id = $1`,
			id, recv.URL+"/"+user, e.head())
	}
	e.sos("B", nil, "active", time.Minute)
	e.srv.haDeliverAll(context.Background())
	mu.Lock()
	defer mu.Unlock()
	if len(got["/A"]) != 1 || !strings.Contains(got["/A"][0], `"sos"`) || !strings.Contains(got["/A"][0], e.ids["B"]) {
		t.Fatalf("circle webhook: %v", got["/A"])
	}
	if len(got["/C"]) != 0 {
		t.Fatalf("outsider webhook: %v", got["/C"])
	}
}

func TestHAEventsRespectJoinTimes(t *testing.T) {
	e := newHAEnv(t)
	c1 := e.createCircle("A", "Joined late", "B", "D")
	tok, _ := e.mint("A", []string{c1}, "events", "presence", "driving", "location")
	after := e.head()
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '1 hour' WHERE circle_id = $1 AND user_id = ANY($2::uuid[])`,
		c1, []string{e.ids["A"], e.ids["D"]})
	add := func(kind, user, label string, ago time.Duration, data map[string]any) {
		if data == nil {
			data = map[string]any{}
		}
		data["label"] = label
		e.srv.haInsertEvent(context.Background(), kind, e.ids[user], "join:"+user+label+time.Now().String(), "", "", "", time.Now().Add(-ago), data)
	}
	add("low_battery", "B", "old", 2*time.Hour, nil)
	add("low_battery", "B", "new", time.Minute, nil)
	add("trip_end", "B", "began before", 50*time.Minute, map[string]any{"duration_s": 1800})
	add("trip_end", "B", "began after", 30*time.Minute, map[string]any{"duration_s": 600})
	add("low_battery", "A", "own old", 2*time.Hour, nil)
	labels := func(user string) string {
		var out []string
		for _, ev := range e.eventsOf(tok, after, user) {
			out = append(out, ev["data"].(map[string]any)["label"].(string))
		}
		return strings.Join(out, ",")
	}
	if got := labels("B"); got != "new,began after" {
		t.Errorf("events of B: %q", got)
	}
	if got := labels("A"); got != "own old" {
		t.Errorf("own events: %q", got)
	}

	// Alarms: open ones are shown to a newcomer, closed ones only when both
	// people were already in the circle.
	after = e.head()
	e.sos("B", nil, "resolved", 2*time.Hour) // before A joined
	if evs := e.eventsOf(tok, after, "B"); len(evs) != 0 {
		t.Errorf("closed SOS from before the owner joined: %v", evs)
	}
	e.sos("B", nil, "active", 2*time.Hour)
	if evs := e.eventsOf(tok, after, "B"); len(evs) != 1 {
		t.Errorf("open SOS from before the owner joined: %v", evs)
	}
	e.sos("B", nil, "resolved", 10*time.Minute)
	if evs := e.eventsOf(tok, after, "B"); len(evs) != 2 {
		t.Errorf("closed SOS from after both joined: %v", evs)
	}
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '9 hours' WHERE circle_id = $1 AND user_id = $2`, c1, e.ids["A"])
	after = e.head()
	e.sos("D", nil, "resolved", 2*time.Hour) // before the sender joined
	if evs := e.eventsOf(tok, after, "D"); len(evs) != 0 {
		t.Errorf("closed SOS from before the sender joined: %v", evs)
	}
	e.exec(`UPDATE circle_members SET joined_at = now() - interval '1 hour' WHERE circle_id = $1 AND user_id = $2`, c1, e.ids["A"])
	crash := func(resolved any, ago time.Duration) {
		var id string
		e.scan(&id, `INSERT INTO crash_events (user_id, occurred_at, brake_mps2, speed_before_mps, resolved_at)
			VALUES ($1, now() - $2::interval, 9, 20, $3) RETURNING id::text`, e.ids["B"], pgSeconds(ago), resolved)
		e.srv.haInsertEvent(context.Background(), "crash", e.ids["B"], "crash:"+id, id, "", "", time.Now().Add(-ago), nil)
	}
	after = e.head()
	crash(time.Now(), 3*time.Hour)
	if evs := e.eventsOf(tok, after, "B"); len(evs) != 0 {
		t.Errorf("closed crash from before the owner joined: %v", evs)
	}
	crash(nil, 2*time.Hour)
	if evs := e.eventsOf(tok, after, "B"); len(evs) != 1 {
		t.Errorf("open crash from before the owner joined: %v", evs)
	}
}

// familyPlace adds a family-wide place, with user inside it now.
func (e *circleEnv) familyPlace(fam, name, user string) string {
	e.t.Helper()
	var place, gf string
	e.scan(&place, `INSERT INTO places (family_id, name, type, geom, radius_meters)
		VALUES ($1,$2,'custom',ST_SetSRID(ST_MakePoint(1,2),4326),100) RETURNING id::text`, fam, name)
	e.scan(&gf, `INSERT INTO geofences (family_id, place_id, user_id) VALUES ($1,$2,$3) RETURNING id::text`, fam, place, e.ids[user])
	e.exec(`INSERT INTO geofence_events (geofence_id, user_id, place_id, event_type) VALUES ($1,$2,$3,'enter')`, gf, e.ids[user], place)
	return place
}

func TestHAFamilyPlacesStayInTheFamily(t *testing.T) {
	e := newHAEnv(t)
	fam := e.scopeFamily("B", "C")
	e.addMember(fam, "A") // in the family's circle, not in the family
	place := e.familyPlace(fam, "SecretSpot", "B")
	scopes := []string{"events", "presence", "places"}
	relative, _ := e.mint("C", []string{fam}, scopes...)
	guest, _ := e.mint("A", []string{fam}, scopes...)
	after := e.head()
	e.srv.haInsertEvent(context.Background(), "arrival", e.ids["B"], "geo:"+place, "", place, "SecretSpot", time.Now(), nil)

	check := func(what string) {
		t.Helper()
		if evs := e.eventsOf(relative, after, "B"); len(evs) != 1 {
			t.Errorf("%s: relative's events: %v", what, evs)
		}
		if evs := e.eventsOf(guest, after, "B"); len(evs) != 0 {
			t.Errorf("%s: guest's events: %v", what, evs)
		}
	}
	check("place exists")
	for _, path := range []string{"places", "members"} {
		if _, _, raw := e.get(relative, "/integrations/ha/v1/"+path); !strings.Contains(raw, "SecretSpot") {
			t.Errorf("relative %s: %s", path, raw)
		}
		if code, _, raw := e.get(guest, "/integrations/ha/v1/"+path); code != 200 || strings.Contains(raw, "SecretSpot") || strings.Contains(raw, place) {
			t.Errorf("guest %s: %d %s", path, code, raw)
		}
	}
	e.exec(`DELETE FROM places WHERE id = $1`, place)
	check("place deleted")
}

func TestLivePlaceNamesStayInTheFamily(t *testing.T) {
	e := newCircleEnv(t)
	fam := e.scopeFamily("B", "C")
	c1 := e.createCircle("A", "Friends", "B")
	e.familyPlace(fam, "SecretSpot", "B")
	other := e.scopeFamily("D") // a viewer with a family of their own
	e.addMember(c1, "D")
	_ = other

	list := func(user, circle string) string {
		_, _, raw := e.do(user, "GET", "/family/members?circle_id="+circle, nil)
		return string(raw)
	}
	snap := func(user, circle string) string {
		ms, err := e.srv.circleMembersSnapshot(context.Background(), []string{circle}, e.ids[user])
		if err != nil {
			t.Fatal(err)
		}
		b, _ := json.Marshal(ms)
		return string(b)
	}
	for how, read := range map[string]func(string, string) string{"list": list, "snapshot": snap} {
		if raw := read("C", fam); !strings.Contains(raw, "SecretSpot") {
			t.Errorf("%s: relative does not see the place: %s", how, raw)
		}
		if raw := read("B", c1); !strings.Contains(raw, "SecretSpot") {
			t.Errorf("%s: own place is missing: %s", how, raw)
		}
		for _, v := range []string{"A", "D"} {
			raw := read(v, c1)
			if !strings.Contains(raw, "UserB") || strings.Contains(raw, "SecretSpot") {
				t.Errorf("%s: %s: %s", how, v, raw)
			}
		}
	}
}

// Somebody who left the family is no longer tracked at its places, so relatives
// they still share a circle with must not see them "at" one for ever.
func TestFamilyPlacePresenceEndsWhenTheMemberLeavesTheFamily(t *testing.T) {
	e := newHAEnv(t)
	fam := e.scopeFamily("B", "C")
	e.familyPlace(fam, "SecretSpot", "B")
	tok, _ := e.mint("C", []string{fam}, "presence")
	seen := func() (list, ha bool) {
		_, _, raw := e.do("C", "GET", "/family/members?circle_id="+fam, nil)
		_, _, hraw := e.get(tok, "/integrations/ha/v1/members")
		if !strings.Contains(string(raw), "UserB") || !strings.Contains(hraw, "UserB") {
			t.Fatalf("B is not listed: %s %s", raw, hraw)
		}
		return strings.Contains(string(raw), "SecretSpot"), strings.Contains(hraw, "SecretSpot")
	}
	if list, ha := seen(); !list || !ha {
		t.Fatalf("while in the family: list %v, HA %v", list, ha)
	}
	e.exec(`UPDATE users SET family_id = NULL WHERE id = $1`, e.ids["B"])
	e.exec(`DELETE FROM circle_members WHERE circle_id = $1 AND user_id = $2`, fam, e.ids["B"])
	e.addMember(fam, "B") // back in the circle by invite, not in the family
	if list, ha := seen(); list || ha {
		t.Fatalf("after leaving the family: list %v, HA %v", list, ha)
	}
}

func TestAvatarFollowsCircles(t *testing.T) {
	e := newCircleEnv(t)
	e.srv.AuthLimit = sms.NewLimiter()
	e.rt.Get("/family/members/{id}/avatar", e.srv.GetFamilyMemberAvatar)
	e.rt.Put("/api/profile/avatar", e.srv.PutProfileAvatar)
	e.rt.Delete("/api/profile/avatar", e.srv.DeleteProfileAvatar)
	c1 := e.createCircle("A", "Photos", "B")
	e.createCircle("C", "Others", "D")
	ts := e.streamServer()
	mate, _ := e.dial(ts, "A", "")
	mate.expect("members")
	outsider, _ := e.dial(ts, "C", "")
	outsider.expect("members")

	req := httptest.NewRequest("PUT", "/api/profile/avatar", bytes.NewReader(encodePNG(t, 8, 8)))
	req.Header.Set("X-Test-User", e.ids["B"])
	req.Header.Set("Content-Type", "image/png")
	rec := httptest.NewRecorder()
	e.rt.ServeHTTP(rec, req)
	if rec.Code != 204 {
		t.Fatalf("upload: %d %s", rec.Code, rec.Body)
	}
	if f := mate.expect("avatar"); f["user_id"] != e.ids["B"] || f["has_avatar"] != true {
		t.Fatalf("circle mate's frame: %v", f)
	}
	outsider.quiet()

	path := "/family/members/" + e.ids["B"] + "/avatar"
	e.mustCode("A", "GET", path, nil, 200)
	e.mustCode("A", "GET", "/family/members/"+strings.ToUpper(e.ids["B"])+"/avatar", nil, 200)
	e.mustCode("B", "GET", path, nil, 200)
	e.mustCode("C", "GET", path, nil, 404)
	e.mustCode("E", "GET", path, nil, 404)
	e.mustCode("A", "GET", "/family/members/not-a-uuid/avatar", nil, 404)
	e.mustCode("B", "GET", "/family/members/"+e.ids["A"]+"/avatar", nil, 404) // no photo

	e.mustCode("B", "DELETE", "/api/profile/avatar", nil, 204)
	if f := mate.expect("avatar"); f["has_avatar"] != false {
		t.Fatalf("removal frame: %v", f)
	}
	// An ended circle no longer opens the photo.
	e.exec(`UPDATE users SET avatar_data = '\x01', avatar_content_type = 'image/png', avatar_updated_at = now() WHERE id = $1`, e.ids["B"])
	e.mustCode("A", "GET", path, nil, 200)
	e.exec(`UPDATE circles SET ended_at = now(), expires_at = now() WHERE id = $1`, c1)
	e.mustCode("A", "GET", path, nil, 404)
}

func TestExportWithCircleOnlyPlace(t *testing.T) {
	e := newCircleEnv(t)
	e.srv.AuthLimit = sms.NewLimiter()
	e.rt.Get("/me/export", e.srv.ExportMe)
	c1 := e.createCircle("A", "Places", "B")
	for _, u := range []string{"A", "B"} {
		e.exec(`INSERT INTO places (circle_id, created_by, name, type, geom, radius_meters)
			VALUES ($1,$2,$3,'custom',ST_SetSRID(ST_MakePoint(1,2),4326),100)`, c1, e.ids[u], "PlaceOf"+u)
	}
	m := e.mustCode("A", "GET", "/me/export", nil, 200)
	ps, _ := m["places_created"].([]any)
	if m["complete"] != true || len(ps) != 1 {
		t.Fatalf("export: %v", m)
	}
	if p := ps[0].(map[string]any); p["name"] != "PlaceOfA" || p["circle_id"] != c1 || p["family_id"] != nil {
		t.Fatalf("place: %v", p)
	}
}

// ---- driving report and weekly summary ------------------------------------

// drivingEnv adds the two driving endpoints to a circleEnv.
func drivingEnv(t *testing.T) *circleEnv {
	e := newCircleEnv(t)
	e.rt.Get("/trips/report", e.srv.TripsReport)
	e.rt.Get("/trips/weekly-summary", e.srv.WeeklySummary)
	return e
}

// driveAt stores a drive with one hard brake.
func (e *circleEnv) driveAt(user string, at time.Time) {
	e.t.Helper()
	var id string
	e.scan(&id, `INSERT INTO trips (user_id, started_at, ended_at, distance_m, max_speed_mps, avg_speed_mps, mode, speed_source,
		start_lat, start_lon, end_lat, end_lon, point_count)
		VALUES ($1,$2,$3,20000,20,15,'driving','device_gps',1,2,1.1,2,10) RETURNING id::text`, e.ids[user], at, at.Add(10*time.Minute))
	e.exec(`INSERT INTO trip_events (trip_id, user_id, kind, started_at, ended_at, magnitude, lat, lon)
		VALUES ($1,$2,'hard_brake',$3,$3,4,1,2)`, id, e.ids[user], at.Add(time.Minute))
}

type driveCount struct{ cur, prev, curBrakes, prevBrakes int }

func (e *circleEnv) weekly(user, query string) map[string]driveCount {
	e.t.Helper()
	code, _, raw := e.do(user, "GET", "/trips/weekly-summary"+query, nil)
	var out struct {
		Members []weekMember `json:"members"`
	}
	if err := json.Unmarshal(raw, &out); code != 200 || err != nil {
		e.t.Fatalf("weekly %s: %d %s", user, code, raw)
	}
	m := map[string]driveCount{}
	for _, x := range out.Members {
		m[x.Name] = driveCount{x.Current.Drives, x.Previous.Drives, x.Current.Events.HardBrake, x.Previous.Events.HardBrake}
	}
	return m
}

func (e *circleEnv) wantCounts(what string, got, want map[string]driveCount) {
	e.t.Helper()
	if len(got) != len(want) {
		e.t.Errorf("%s: got %v want %v", what, got, want)
		return
	}
	for n, w := range want {
		if got[n] != w {
			e.t.Errorf("%s: %s: got %+v want %+v", what, n, got[n], w)
		}
	}
}

// thisWeek returns the bounds of this and last week as the endpoint sees them.
func thisWeek(t *testing.T) reportPeriod {
	per, msg := computeReportPeriod("week", "", time.Now(), 0)
	if msg != "" {
		t.Fatal(msg)
	}
	return per
}

func TestWeeklySummaryJoinTimeFloor(t *testing.T) {
	e := drivingEnv(t)
	c1 := e.createCircle("A", "Weekly", "B")
	per := thisWeek(t)
	joined := per.start.Add(24 * time.Hour)
	for _, u := range []string{"A", "B"} {
		e.driveAt(u, per.prevStart.Add(24*time.Hour))
		e.driveAt(u, per.start.Add(time.Hour))
		e.driveAt(u, joined.Add(time.Hour))
	}
	e.exec(`UPDATE circle_members SET joined_at = $3 WHERE circle_id = $1 AND user_id = $2`, c1, e.ids["A"], joined)
	all, late := driveCount{2, 1, 2, 1}, driveCount{1, 0, 1, 0}
	e.wantCounts("newcomer", e.weekly("A", "?circle_id="+c1), map[string]driveCount{"UserA": all, "UserB": late})
	// The later of the two join times counts, so the newcomer's own past stays closed too.
	e.wantCounts("long-standing member", e.weekly("B", "?circle_id="+c1), map[string]driveCount{"UserA": late, "UserB": all})
	e.mustCode("C", "GET", "/trips/weekly-summary?circle_id="+c1, nil, 404)
}

func TestDrivingWithoutCircleIDCoversAllCirclesOfAFamilylessCaller(t *testing.T) {
	e := drivingEnv(t)
	old := e.createCircle("A", "Old", "B", "D")
	young := e.createCircle("C", "Young", "A", "D")
	hidden := e.createCircle("E", "Not mine", "P")
	per := thisWeek(t)
	joined := per.start.Add(24 * time.Hour)
	e.exec(`UPDATE circle_members SET joined_at = $3 WHERE circle_id = $1 AND user_id = $2`, young, e.ids["A"], joined)
	// D is in both circles but shares only in the one A joined late.
	e.exec(`UPDATE circle_members SET sharing_enabled = false WHERE circle_id = $1 AND user_id = $2`, old, e.ids["D"])
	for _, u := range []string{"A", "B", "C", "D", "E"} {
		e.driveAt(u, per.prevStart.Add(24*time.Hour))
		e.driveAt(u, per.start.Add(time.Hour))
		e.driveAt(u, joined.Add(time.Hour))
	}
	all, late := driveCount{2, 1, 2, 1}, driveCount{1, 0, 1, 0}
	want := map[string]driveCount{"UserA": all, "UserB": all, "UserC": late, "UserD": late}
	e.wantCounts("weekly", e.weekly("A", ""), want)

	report := func(query string) (map[string]driveCount, daysResp, int) {
		t.Helper()
		code, _, raw := e.do("A", "GET", "/trips/report"+query, nil)
		var rr reportResp
		var dr daysResp
		if code != 200 || json.Unmarshal(raw, &rr) != nil || json.Unmarshal(raw, &dr) != nil {
			t.Fatalf("report: %d %s", code, raw)
		}
		got := map[string]driveCount{}
		for _, m := range rr.Members {
			got[m.Name] = driveCount{m.Drives, 0, m.Events.HardBrake, m.PrevEvents.HardBrake}
		}
		return got, dr, rr.Previous.Drives
	}
	for n, c := range want {
		c.prev = 0 // the report has no per-member previous drives; see the total
		want[n] = c
	}
	got, dr, prev := report("")
	e.wantCounts("report", got, want)
	if prev != 2 {
		t.Errorf("previous drives: %d", prev)
	}
	inDays := 0
	for _, d := range dr.Days {
		inDays += d.Drives
	}
	if inDays != 6 || len(dr.Recent) != 6 {
		t.Errorf("days %d, recent %d, want 6 and 6", inDays, len(dr.Recent))
	}

	// One chosen circle stays one circle, and somebody else's stays closed.
	got, _, _ = report("?circle_id=" + strings.ToUpper(old))
	e.wantCounts("one circle", got, map[string]driveCount{"UserA": want["UserA"], "UserB": want["UserB"]})
	for _, path := range []string{"/trips/report", "/trips/weekly-summary"} {
		e.mustCode("A", "GET", path+"?circle_id="+hidden, nil, 404)
	}

	// A caller with a family still gets the family's circle only.
	fam := e.scopeFamily("A", "P")
	_ = fam
	if m := e.weekly("A", ""); len(m) != 2 || m["UserB"] != (driveCount{}) {
		t.Errorf("caller with a family: %v", m)
	}
}

func TestDrivingWithoutCircleIDNeedsACircle(t *testing.T) {
	e := drivingEnv(t)
	for _, path := range []string{"/trips/report", "/trips/weekly-summary"} {
		e.mustCode("D", "GET", path, nil, 404)
	}
}

// Events and the drive totals leave out what the member did not share then.
func TestHALeavesOutPausesAndFinishedAlarmPositions(t *testing.T) {
	e := newHAEnv(t)
	c1 := e.createCircle("A", "HA gaps", "B")
	tok, _ := e.mint("A", []string{c1}, "events", "presence", "driving", "location")
	now := time.Now().UTC().Truncate(time.Second)
	e.exec(`INSERT INTO sharing_gaps (user_id, started_at, ended_at) VALUES ($1,$2,$3)`, e.ids["B"], now.Add(-3*time.Hour), now.Add(-2*time.Hour))
	after := e.head()
	for _, at := range []time.Time{now.Add(-150 * time.Minute), now.Add(-time.Hour)} { // during the pause, after it
		e.driveAt("B", at)
		var id string
		e.scan(&id, `SELECT id::text FROM trips WHERE user_id = $1 AND started_at = $2`, e.ids["B"], at)
		e.srv.haInsertEvent(context.Background(), "trip_start", e.ids["B"], "trip_start:"+id, id, "", "", at, nil)
		e.srv.haInsertEvent(context.Background(), "trip_end", e.ids["B"], "trip_end:"+id, id, "", "", at.Add(10*time.Minute), map[string]any{"duration_s": 600})
	}
	// Began before the pause, ended in it: neither half is told.
	straddle := now.Add(-3*time.Hour - 5*time.Minute)
	e.driveAt("B", straddle)
	var id string
	e.scan(&id, `SELECT id::text FROM trips WHERE user_id = $1 AND started_at = $2`, e.ids["B"], straddle)
	e.srv.haInsertEvent(context.Background(), "trip_start", e.ids["B"], "trip_start:"+id, id, "", "", straddle, nil)
	if evs := e.eventsOf(tok, after, "B"); len(evs) != 2 {
		t.Errorf("drive events: %v", evs)
	}
	_, _, raw := e.get(tok, "/integrations/ha/v1/members")
	if !strings.Contains(raw, `"drives_24h":1`) {
		t.Errorf("drive totals: %s", raw)
	}

	after = e.head()
	e.sos("B", nil, "active", time.Minute)
	e.sos("B", nil, "resolved", 150*time.Minute) // an SOS shares also during a pause
	evs := e.eventsOf(tok, after, "B")
	if len(evs) != 2 {
		t.Fatalf("SOS events: %v", evs)
	}
	if loc := evs[0]["location"].(map[string]any); loc["lat"] != 44.4444 {
		t.Errorf("active SOS: %v", loc)
	}
	if loc := evs[1]["location"].(map[string]any); loc["lat"] != nil || loc["reason"] != "resolved" {
		t.Errorf("finished SOS: %v", loc)
	}
}
