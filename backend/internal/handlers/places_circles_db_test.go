package handlers

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
	"time"
)

// Places, geofences (place alerts) and the member list for users who belong
// only to app-made circles (users.family_id NULL). They used to get 404
// "no family" on every one of these.

func newCircleOnlyPlaceEnv(t *testing.T) *alertCircleEnv {
	t.Helper()
	e := newAlertCircleEnv(t)
	e.rt.Get("/family/places", e.srv.ListPlaces)
	e.rt.Post("/family/places", e.srv.CreatePlace)
	e.rt.Patch("/family/places/{id}", e.srv.UpdatePlace)
	e.rt.Delete("/family/places/{id}", e.srv.DeletePlace)
	e.rt.Get("/family/geofences", e.srv.ListGeofences)
	e.rt.Post("/family/geofences", e.srv.CreateGeofence)
	e.rt.Patch("/family/geofences/{id}", e.srv.UpdateGeofence)
	e.rt.Delete("/family/geofences/{id}", e.srv.DeleteGeofence)
	t.Cleanup(func() {
		for _, id := range e.ids {
			_, _ = e.pool.Exec(context.Background(), `DELETE FROM places WHERE created_by = $1`, id)
		}
	})
	return e
}

func (e *alertCircleEnv) ids2(path, user string) map[string]map[string]any {
	e.t.Helper()
	code, _, raw := e.do(user, "GET", path, nil)
	if code != 200 {
		e.t.Fatalf("%s GET %s: %d %s", user, path, code, raw)
	}
	var list []map[string]any
	if err := json.Unmarshal(raw, &list); err != nil {
		e.t.Fatalf("%s: %v %s", path, err, raw)
	}
	out := map[string]map[string]any{}
	for _, m := range list {
		out[m["id"].(string)] = m
	}
	return out
}

func TestCircleOnlyPlacesAndAuthorization(t *testing.T) {
	e := newCircleOnlyPlaceEnv(t)
	c1 := e.createCircle("A", "Trip", "B") // A admin, B member
	e.createCircle("C", "Other", "D")      // strangers

	if got := e.ids2("/family/places", "A"); len(got) != 0 {
		t.Fatalf("new circle has places %v", got)
	}
	// No circle_id: the only circle is used.
	p := e.mustCode("A", "POST", "/family/places", map[string]any{
		"name": "Camp", "type": "custom", "lat": 10.0, "lon": 20.0, "radius_meters": 150.0}, 201)
	pid := p["id"].(string)
	if p["circle_id"] != c1 || p["family_id"] != "" {
		t.Fatalf("place scope %v / %v, want circle %s and no family", p["circle_id"], p["family_id"], c1)
	}
	if _, ok := e.ids2("/family/places", "B")[pid]; !ok {
		t.Fatal("circle mate does not see the place")
	}
	for _, n := range []string{"C", "D", "P"} {
		if _, ok := e.ids2("/family/places", n)[pid]; ok {
			t.Fatalf("stranger %s sees the place", n)
		}
	}
	// Strangers cannot touch it; a member who is not the creator cannot edit it.
	e.mustCode("C", "PATCH", "/family/places/"+pid, map[string]any{"name": "x"}, 404)
	e.mustCode("C", "DELETE", "/family/places/"+pid, nil, 404)
	e.mustCode("B", "PATCH", "/family/places/"+pid, map[string]any{"name": "x"}, 403)
	// It cannot become "family-wide": there is no family.
	e.mustCode("A", "PATCH", "/family/places/"+pid, map[string]any{"circle_id": nil}, 400)
	// Nor be moved to a circle the creator is not in.
	other := e.createCircle("D", "Third")
	e.mustCode("A", "PATCH", "/family/places/"+pid, map[string]any{"circle_id": other}, 400)
	upd := e.mustCode("A", "PATCH", "/family/places/"+pid, map[string]any{"name": "Base camp"}, 200)
	if upd["name"] != "Base camp" {
		t.Fatalf("update %v", upd)
	}
	// Overlap is checked against the places the user can see.
	e.mustCode("B", "POST", "/family/places", map[string]any{
		"name": "Near", "lat": 10.0001, "lon": 20.0001, "radius_meters": 100.0}, 400)
	// In two circles, a place must name its circle.
	e.createCircle("C", "Work", "A")
	e.mustCode("A", "POST", "/family/places", map[string]any{
		"name": "Far", "lat": 40.0, "lon": 40.0, "radius_meters": 100.0}, 400)
	e.mustCode("A", "POST", "/family/places", map[string]any{
		"name": "Far", "lat": 40.0, "lon": 40.0, "radius_meters": 100.0, "circle_id": other}, 400)

	// Removal ends access.
	e.mustCode("A", "DELETE", "/circles/"+c1+"/members/"+e.ids["B"], nil, 200)
	if _, ok := e.ids2("/family/places", "B")[pid]; ok {
		t.Fatal("removed member still sees the place")
	}
	e.mustCode("A", "DELETE", "/family/places/"+pid, nil, 200)
	if _, ok := e.ids2("/family/places", "A")[pid]; ok {
		t.Fatal("deleted place still listed")
	}
}

func TestCircleOnlyGeofencesFireToCircleMates(t *testing.T) {
	e := newCircleOnlyPlaceEnv(t)
	c1 := e.createCircle("A", "Trip", "B", "E")
	e.createCircle("C", "Other", "D")
	e.devices("B", "C", "D", "E")
	pid := e.mustCode("A", "POST", "/family/places", map[string]any{
		"name": "School", "lat": 50.0, "lon": 8.0, "radius_meters": 200.0}, 201)["id"].(string)

	// Strangers cannot attach a geofence to it or track someone outside the circle.
	e.mustCode("C", "POST", "/family/geofences", map[string]any{"place_id": pid}, 404)
	e.mustCode("B", "POST", "/family/geofences", map[string]any{"place_id": pid, "user_id": e.ids["C"]}, 404)

	g := e.mustCode("B", "POST", "/family/geofences", map[string]any{"place_id": pid, "user_id": e.ids["A"]}, 201)
	gid := g["id"].(string)
	if g["family_id"] != "" {
		t.Fatalf("circle geofence has family %v", g["family_id"])
	}
	for _, n := range []string{"A", "B", "E"} {
		if _, ok := e.ids2("/family/geofences", n)[gid]; !ok {
			t.Fatalf("%s does not list the geofence", n)
		}
	}
	if _, ok := e.ids2("/family/geofences", "C")[gid]; ok {
		t.Fatal("stranger lists the geofence")
	}
	e.mustCode("C", "PATCH", "/family/geofences/"+gid, map[string]any{"enabled": false}, 404)
	e.mustCode("C", "DELETE", "/family/geofences/"+gid, nil, 404)
	e.mustCode("E", "PATCH", "/family/geofences/"+gid, map[string]any{"enabled": false}, 403)
	e.mustCode("B", "PATCH", "/family/geofences/"+gid, map[string]any{"exit_notify": false}, 200)

	// A arrives: B and E are told, nobody else, and A never.
	ctx := context.Background()
	t0 := time.Now().Add(-time.Minute)
	e.srv.evaluateGeofences(ctx, e.ids["A"], 9.0, 51.0, t0, nil)                     // baseline: outside
	e.srv.evaluateGeofences(ctx, e.ids["A"], 8.0, 50.0, t0.Add(30*time.Second), nil) // enters
	deadline := time.Now().Add(5 * time.Second)
	for {
		got := e.pushedTo()
		if got["B"] == 1 && got["E"] == 1 {
			if got["C"] != 0 || got["D"] != 0 || got["A"] != 0 {
				t.Fatalf("geofence push leaked: %v", got)
			}
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("arrival push %v, want B and E", got)
		}
		time.Sleep(20 * time.Millisecond)
	}
	e.push.mu.Lock()
	for _, n := range e.push.sent {
		if !strings.Contains(n.Title+n.Body, "School") {
			t.Errorf("push without the place: %+v", n)
		}
	}
	e.push.mu.Unlock()

	// A stops sharing in the circle: no more place alerts about A.
	e.mustCode("A", "PUT", "/circles/"+c1+"/sharing", map[string]bool{"enabled": false}, 200)
	time.Sleep(200 * time.Millisecond) // let the arrival dispatch finish
	e.push.mu.Lock()
	before := len(e.push.sent)
	e.push.mu.Unlock()
	e.srv.evaluateGeofences(ctx, e.ids["A"], 9.0, 51.0, t0.Add(2*time.Minute), nil)
	e.srv.evaluateGeofences(ctx, e.ids["A"], 8.0, 50.0, t0.Add(3*time.Minute), nil)
	time.Sleep(200 * time.Millisecond)
	e.push.mu.Lock()
	after := len(e.push.sent)
	e.push.mu.Unlock()
	if after != before {
		t.Fatalf("place alert sent while A does not share: %d -> %d", before, after)
	}

	e.mustCode("B", "DELETE", "/family/geofences/"+gid, nil, 200)
	if _, ok := e.ids2("/family/geofences", "A")[gid]; ok {
		t.Fatal("deleted geofence still listed")
	}
}

func TestCircleOnlyMemberListWithoutCircleParam(t *testing.T) {
	e := newCircleOnlyPlaceEnv(t)
	e.createCircle("A", "Trip", "B")
	e.createCircle("C", "Other", "D")
	_, _, raw := e.do("A", "GET", "/family/members", nil)
	body := string(raw)
	if !strings.Contains(body, e.ids["B"]) || strings.Contains(body, e.ids["C"]) {
		t.Fatalf("member list for a circle-only user: %s", body)
	}
	e.mustCode("P", "GET", "/family/members", nil, 404)
}
