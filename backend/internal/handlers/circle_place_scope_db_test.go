package handlers

import (
	"context"
	"os"
	"testing"
	"time"
)

// Arrive/leave alerts on a circle place made by someone who has a family: they
// belong to the circle, not to that family. Needs TEST_DATABASE_URL.

// newMixedPlaceEnv: A and D are one family; circle X is A, B and C, of whom B
// has no family and C has another one; E is in neither.
func newMixedPlaceEnv(t *testing.T) (e *alertCircleEnv, fam, x string) {
	t.Helper()
	e = newCircleOnlyPlaceEnv(t)
	e.rt.Put("/api/admin/places/{id}", e.srv.AdminUpdatePlace)
	var other string
	for _, f := range []*string{&fam, &other} {
		if err := e.pool.QueryRow(context.Background(), `INSERT INTO families (name) VALUES ('mixed') RETURNING id`).Scan(f); err != nil {
			t.Fatal(err)
		}
		id := *f
		t.Cleanup(func() {
			_, _ = e.pool.Exec(context.Background(), `UPDATE users SET family_id = NULL WHERE family_id = $1`, id)
			_, _ = e.pool.Exec(context.Background(), `DELETE FROM families WHERE id = $1`, id)
		})
	}
	for n, f := range map[string]string{"A": fam, "D": fam, "C": other} {
		if _, err := e.pool.Exec(context.Background(), `UPDATE users SET family_id = $1, role = 'member' WHERE id = $2`, f, e.ids[n]); err != nil {
			t.Fatal(err)
		}
	}
	x = e.createCircle("A", "Mixed", "B", "C")
	e.devices("A", "B", "C", "D", "E")
	return e, fam, x
}

func (e *alertCircleEnv) place(user, name string, lat float64, circle any) string {
	e.t.Helper()
	return e.mustCode(user, "POST", "/family/places", map[string]any{
		"name": name, "lat": lat, "lon": 8.0, "radius_meters": 200.0, "circle_id": circle}, 201)["id"].(string)
}

func (e *alertCircleEnv) geofence(user, place string, tracked any) (id, family string) {
	e.t.Helper()
	g := e.mustCode(user, "POST", "/family/geofences", map[string]any{"place_id": place, "user_id": tracked}, 201)
	return g["id"].(string), g["family_id"].(string)
}

// arrive moves a person from outside to the given latitude and returns who was
// pushed about it, after waiting for want people.
func (e *alertCircleEnv) arrive(user string, lat float64, want int) map[string]int {
	e.t.Helper()
	e.push.mu.Lock()
	e.push.sent = nil
	e.push.mu.Unlock()
	now := time.Now()
	e.srv.evaluateGeofences(context.Background(), e.ids[user], 9.0, 1.0, now, nil)
	e.srv.evaluateGeofences(context.Background(), e.ids[user], 8.0, lat, now.Add(time.Millisecond), nil)
	deadline := time.Now().Add(5 * time.Second)
	for len(e.pushedTo()) < want && time.Now().Before(deadline) {
		time.Sleep(10 * time.Millisecond)
	}
	time.Sleep(150 * time.Millisecond) // anyone who should not be told would show up now
	return e.pushedTo()
}

func (e *alertCircleEnv) wantPushed(what string, got map[string]int, names ...string) {
	e.t.Helper()
	ok := len(got) == len(names)
	for _, n := range names {
		ok = ok && got[n] == 1
	}
	if !ok {
		e.t.Fatalf("%s: pushed to %v, want exactly %v", what, got, names)
	}
}

func (e *alertCircleEnv) geofenceRow(id string) (family string, enabled bool, states int) {
	e.t.Helper()
	if err := e.pool.QueryRow(context.Background(), `
		SELECT COALESCE(family_id::text, ''), enabled, (SELECT count(*) FROM geofence_states s WHERE s.geofence_id = g.id)
		FROM geofences g WHERE id = $1`, id).Scan(&family, &enabled, &states); err != nil {
		e.t.Fatal(err)
	}
	return
}

func TestCirclePlaceAlertsReachMembersOutsideTheFamily(t *testing.T) {
	e, fam, x := newMixedPlaceEnv(t)
	cabin := e.place("A", "Cabin", 50, x)
	if _, f := e.geofence("A", cabin, nil); f != "" {
		t.Fatalf("circle place alert is scoped to family %q", f)
	}
	e.wantPushed("A at the circle place", e.arrive("A", 50, 2), "B", "C")
	// Everyone in the circle is tracked, family or not.
	e.wantPushed("B at the circle place", e.arrive("B", 50, 2), "A", "C")
	// Family member D is not in the circle: neither told nor tracked.
	e.wantPushed("D at the circle place", e.arrive("D", 50, 0))
	e.mustCode("D", "POST", "/family/geofences", map[string]any{"place_id": cabin}, 404)

	// A family-wide place stays with the family.
	home := e.place("A", "Home", 60, nil)
	if _, f := e.geofence("A", home, nil); f != fam {
		t.Fatalf("family place alert has family %q, want %q", f, fam)
	}
	e.wantPushed("A at the family place", e.arrive("A", 60, 1), "D")
	e.wantPushed("B at the family place", e.arrive("B", 60, 0))
	e.mustCode("B", "POST", "/family/geofences", map[string]any{"place_id": home}, 404)

	// Not sharing in the circle: nobody is told.
	e.mustCode("A", "PUT", "/circles/"+x+"/sharing", map[string]bool{"enabled": false}, 200)
	hut := e.place("A", "Hut", 40, x)
	e.geofence("A", hut, nil)
	e.wantPushed("A not sharing", e.arrive("A", 40, 0))
}

func TestChangingAPlaceCircleMovesItsAlerts(t *testing.T) {
	for _, via := range []string{"creator", "admin"} {
		t.Run(via, func(t *testing.T) {
			e, fam, x := newMixedPlaceEnv(t)
			move := func(id string, circle any) {
				t.Helper()
				if via == "admin" {
					e.mustCode("E", "PUT", "/api/admin/places/"+id, map[string]any{"circle_id": circle}, 200)
				} else {
					e.mustCode("A", "PATCH", "/family/places/"+id, map[string]any{"circle_id": circle}, 200)
				}
			}
			pid := e.place("A", "Spot", 50, nil)
			ga, _ := e.geofence("A", pid, e.ids["A"])
			gd, _ := e.geofence("A", pid, e.ids["D"])
			e.wantPushed("family-wide", e.arrive("A", 50, 1), "D")

			// A change that is not about the circle leaves the alerts alone.
			e.mustCode("A", "PATCH", "/family/places/"+pid, map[string]any{"name": "Spot 2", "circle_id": nil}, 200)
			if f, on, n := e.geofenceRow(ga); f != fam || !on || n != 1 {
				t.Fatalf("after a rename: family %q enabled %v states %d", f, on, n)
			}

			move(pid, x)
			if f, on, n := e.geofenceRow(ga); f != "" || !on || n != 0 {
				t.Fatalf("A's alert after moving to the circle: family %q enabled %v states %d", f, on, n)
			}
			if f, on, _ := e.geofenceRow(gd); f != "" || on {
				t.Fatalf("alert about D, who is not in the circle: family %q enabled %v", f, on)
			}
			e.wantPushed("circle", e.arrive("A", 50, 2), "B", "C")
			gb, _ := e.geofence("B", pid, e.ids["B"])

			move(pid, nil)
			if f, on, n := e.geofenceRow(ga); f != fam || !on || n != 0 {
				t.Fatalf("A's alert after moving back: family %q enabled %v states %d", f, on, n)
			}
			if _, on, _ := e.geofenceRow(gb); on {
				t.Fatal("alert about B, who is not in the family, still on")
			}
			e.wantPushed("family-wide again", e.arrive("A", 50, 1), "D")
			e.wantPushed("B at the family-wide place", e.arrive("B", 50, 0))
		})
	}
}

func TestMovingAGeofenceToAnotherPlaceTakesItsScope(t *testing.T) {
	e, fam, x := newMixedPlaceEnv(t)
	home, cabin := e.place("A", "Home", 60, nil), e.place("A", "Cabin", 50, x)
	ga, _ := e.geofence("A", home, e.ids["A"])
	gd, _ := e.geofence("A", home, e.ids["D"])

	// D is not in the circle, so an alert about D cannot move there.
	e.mustCode("A", "PATCH", "/family/geofences/"+gd, map[string]any{"place_id": cabin}, 404)
	if got := e.mustCode("A", "PATCH", "/family/geofences/"+ga, map[string]any{"place_id": cabin}, 200); got["family_id"] != "" {
		t.Fatalf("moved to a circle place but still family %v", got["family_id"])
	}
	e.wantPushed("on the circle place", e.arrive("A", 50, 2), "B", "C")
	if got := e.mustCode("A", "PATCH", "/family/geofences/"+ga, map[string]any{"place_id": home}, 200); got["family_id"] != fam {
		t.Fatalf("moved to a family place but family is %v", got["family_id"])
	}
	e.wantPushed("on the family place", e.arrive("A", 60, 1), "D")

	// B cannot move an alert onto a family place B cannot see.
	gb, _ := e.geofence("B", cabin, e.ids["B"])
	e.mustCode("B", "PATCH", "/family/geofences/"+gb, map[string]any{"place_id": home}, 404)
}

func TestMigrationRescopesCirclePlaceGeofences(t *testing.T) {
	e, fam, x := newMixedPlaceEnv(t)
	ctx := context.Background()
	sql := func(dir string) string {
		b, err := os.ReadFile("../db/migrations/000432_circle_place_geofences." + dir + ".sql")
		if err != nil {
			t.Fatal(err)
		}
		return string(b)
	}
	home, cabin := e.place("A", "Home", 60, nil), e.place("A", "Cabin", 50, x)
	gHome, _ := e.geofence("A", home, nil)
	gCabin, _ := e.geofence("A", cabin, e.ids["A"])
	gMate, _ := e.geofence("B", cabin, e.ids["B"])
	gAboutMate, _ := e.geofence("A", cabin, e.ids["C"])

	tx, err := e.pool.Begin(ctx)
	if err != nil {
		t.Fatal(err)
	}
	defer tx.Rollback(ctx) // the statements cover every row in the database
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := tx.Exec(ctx, q, args...); err != nil {
			t.Fatal(err)
		}
	}
	check := func(when, id, want string) {
		t.Helper()
		var got string
		if err := tx.QueryRow(ctx, `SELECT COALESCE(family_id::text, '') FROM geofences WHERE id = $1`, id).Scan(&got); err != nil || got != want {
			t.Fatalf("%s: family %q, want %q (%v)", when, got, want, err)
		}
	}
	exec(`UPDATE geofences SET family_id = $1 WHERE id = $2`, fam, gCabin) // as stored before
	for _, when := range []string{"up", "up again"} {
		exec(sql("up"))
		check(when, gCabin, "")
		check(when, gHome, fam)
	}
	exec(sql("down"))
	check("down", gCabin, fam)
	check("down", gHome, fam)
	check("down, made by someone outside the family", gMate, "")
	check("down, about someone outside the family", gAboutMate, "")
}

// An arrival being recorded while its place is moved must not be lost: the
// place change waits for it instead of deadlocking with it.
func TestMovingAPlaceDoesNotDeadlockWithAnArrival(t *testing.T) {
	for _, via := range []string{"creator", "admin"} {
		t.Run(via, func(t *testing.T) {
			e, _, x := newMixedPlaceEnv(t)
			ctx := context.Background()
			pid := e.place("A", "Spot", 50, nil)
			gid, _ := e.geofence("A", pid, e.ids["A"])

			// As processGeofence does: lock the geofence, then store the event.
			tx, err := e.pool.Begin(ctx)
			if err != nil {
				t.Fatal(err)
			}
			defer tx.Rollback(ctx)
			var pid1 int
			if err := tx.QueryRow(ctx, `SELECT pg_backend_pid() FROM geofences WHERE id = $1 FOR UPDATE`, gid).Scan(&pid1); err != nil {
				t.Fatal(err)
			}
			code := make(chan int, 1)
			go func() {
				method, path, user := "PATCH", "/family/places/"+pid, "A"
				if via == "admin" {
					method, path, user = "PUT", "/api/admin/places/"+pid, "E"
				}
				c, _, _ := e.do(user, method, path, map[string]any{"circle_id": x})
				code <- c
			}()
			waiting := false
			for end := time.Now().Add(5 * time.Second); !waiting && time.Now().Before(end); time.Sleep(10 * time.Millisecond) {
				if err := e.pool.QueryRow(ctx, `SELECT EXISTS (SELECT 1 FROM pg_stat_activity WHERE $1 = ANY(pg_blocking_pids(pid)))`, pid1).Scan(&waiting); err != nil {
					t.Fatal(err)
				}
			}
			if !waiting {
				t.Fatal("the place change did not wait for the arrival")
			}
			if _, err := tx.Exec(ctx, `SET LOCAL lock_timeout = '500ms'`); err != nil {
				t.Fatal(err)
			}
			if _, err := tx.Exec(ctx, `INSERT INTO geofence_events (geofence_id, user_id, place_id, event_type) VALUES ($1, $2, $3, 'enter')`, gid, e.ids["A"], pid); err != nil {
				t.Fatalf("arrival lost: %v", err)
			}
			if err := tx.Commit(ctx); err != nil {
				t.Fatal(err)
			}
			if c := <-code; c != 200 {
				t.Fatalf("place change answered %d", c)
			}
		})
	}
}
