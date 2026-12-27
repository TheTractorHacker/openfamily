package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"
	"sync"
	"testing"
	"time"
)

// Alerts for users who belong only to app-made circles (users.family_id NULL):
// they used to get 404 "no family" and nobody was told. See alert_circles.go
// for the authorization rule these tests pin down.

type alertCircleEnv struct {
	*circleEnv
	push    *fakePush
	mu      sync.Mutex
	fanouts int
	socks   map[string]*wsClient
}

func newAlertCircleEnv(t *testing.T) *alertCircleEnv {
	t.Helper()
	e := newCircleEnv(t)
	ae := &alertCircleEnv{circleEnv: e, push: &fakePush{}, socks: map[string]*wsClient{}}
	e.srv.Push = ae.push
	e.srv.AlertCfg = AlertLimits{SMSMaxRecipients: 3, SenderSMSPerDay: 10, FamilySMSPerHour: 20, FamilyMaxPerHour: 30, set: true}
	e.srv.auditHook = func(_, _, action, _ string) {
		if action == "alert.fanout" {
			ae.mu.Lock()
			ae.fanouts++
			ae.mu.Unlock()
		}
	}
	e.rt.Post("/alerts/sos", e.srv.PostSOS)
	e.rt.Post("/alerts/help", e.srv.PostHelp)
	e.rt.Post("/alerts/check-in", e.srv.PostCheckIn)
	e.rt.Get("/alerts", e.srv.ListAlerts)
	e.rt.Get("/alerts/{id}", e.srv.GetAlert)
	e.rt.Post("/alerts/{id}/ack", e.srv.AckAlert)
	e.rt.Post("/alerts/{id}/resolve", e.srv.ResolveAlert)
	t.Cleanup(func() {
		for _, id := range e.ids {
			_, _ = e.pool.Exec(context.Background(), `DELETE FROM alerts WHERE user_id = $1`, id)
		}
	})
	return ae
}

func (e *alertCircleEnv) devices(names ...string) {
	e.t.Helper()
	for _, n := range names {
		if _, err := e.pool.Exec(context.Background(),
			`INSERT INTO devices (user_id, platform, unifiedpush_endpoint) VALUES ($1,'android','https://ntfy.example/'||$2)`,
			e.ids[n], n); err != nil {
			e.t.Fatal(err)
		}
	}
}

// connect opens a fake socket for name subscribed to the given circles.
func (e *alertCircleEnv) connect(name string, circleIDs ...string) {
	c := &wsClient{send: make(chan []byte, 32), done: make(chan struct{})}
	e.srv.hub.registerCircles(circleIDs, e.ids[name], c)
	e.socks[name] = c
}

func (e *alertCircleEnv) frames(name, typ string) []map[string]any {
	var out []map[string]any
	c := e.socks[name]
	for len(c.send) > 0 {
		var m map[string]any
		_ = json.Unmarshal(<-c.send, &m)
		if m["type"] == typ {
			out = append(out, m)
		}
	}
	return out
}

func (e *alertCircleEnv) waitFanouts(n int) {
	e.t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for time.Now().Before(deadline) {
		e.mu.Lock()
		got := e.fanouts
		e.mu.Unlock()
		if got >= n {
			return
		}
		time.Sleep(20 * time.Millisecond)
	}
	e.t.Fatalf("fan-out %d did not finish", n)
}

// pushedTo counts pushes per ntfy endpoint suffix (the user's name).
func (e *alertCircleEnv) pushedTo() map[string]int {
	e.push.mu.Lock()
	defer e.push.mu.Unlock()
	out := map[string]int{}
	for _, n := range e.push.sent {
		out[strings.TrimPrefix(n.UnifiedPushEndpoint, "https://ntfy.example/")]++
	}
	return out
}

func (e *alertCircleEnv) list(name string) map[string]alertListItem {
	e.t.Helper()
	code, _, raw := e.do(name, "GET", "/alerts", nil)
	if code != 200 {
		e.t.Fatalf("%s list: %d %s", name, code, raw)
	}
	var p struct {
		Alerts []alertListItem `json:"alerts"`
	}
	if err := json.Unmarshal(raw, &p); err != nil {
		e.t.Fatal(err)
	}
	out := map[string]alertListItem{}
	for _, a := range p.Alerts {
		out[a.ID] = a
	}
	return out
}

func TestCircleOnlyAlertsReachCircleMatesAndNobodyElse(t *testing.T) {
	e := newAlertCircleEnv(t)
	c1 := e.createCircle("A", "Trip", "B")  // A admin, B member
	c2 := e.createCircle("C", "Work", "A")  // C admin, A member
	c3 := e.createCircle("D", "Other", "E") // strangers to A
	var fam *string
	if err := e.pool.QueryRow(context.Background(), `SELECT family_id FROM users WHERE id = $1`, e.ids["A"]).Scan(&fam); err != nil || fam != nil {
		t.Fatalf("A should be circle-only (family_id NULL), got %v %v", fam, err)
	}
	e.devices("A", "B", "C", "D", "E")
	e.connect("A", c1, c2)
	e.connect("B", c1)
	e.connect("C", c2)
	e.connect("D", c3)

	// P is in no circle at all: refused, with a reason the app can show.
	for _, path := range []string{"/alerts/sos", "/alerts/help", "/alerts/check-in"} {
		if got := e.mustCode("P", "POST", path, map[string]any{}, 409); got["code"] != "no_circle" || got["error"] == "" {
			t.Fatalf("%s without a circle: %v", path, got)
		}
	}
	var stored int
	if err := e.pool.QueryRow(context.Background(), `SELECT count(*) FROM alerts WHERE user_id = $1`, e.ids["P"]).Scan(&stored); err != nil || stored != 0 {
		t.Fatalf("refused alerts stored: %d %v", stored, err)
	}

	sos := e.mustCode("A", "POST", "/alerts/sos", map[string]any{"lat": 1.5, "lon": 2.5, "note": "car"}, 201)
	id := sos["id"].(string)
	if sos["position_withheld"] == true {
		t.Fatal("normal circles must not withhold the position")
	}
	e.waitFanouts(1)

	if got := e.pushedTo(); got["B"] != 1 || got["C"] != 1 || got["A"] != 0 || got["D"] != 0 || got["E"] != 0 {
		t.Fatalf("push recipients %v, want exactly B and C once", got)
	}
	for _, n := range []string{"B", "C"} {
		fs := e.frames(n, "alert")
		if len(fs) != 1 || fs[0]["alert_id"] != id || fs[0]["lat"] != 1.5 {
			t.Fatalf("%s ws frames %v", n, fs)
		}
	}
	if fs := e.frames("A", "alert"); len(fs) != 1 {
		t.Fatalf("sender in two circles got %d frames, want 1", len(fs))
	}
	if fs := e.frames("D", "alert"); len(fs) != 0 {
		t.Fatalf("stranger got frames %v", fs)
	}
	var wsRows, pushRows int
	if err := e.pool.QueryRow(context.Background(), `
		SELECT count(*) FILTER (WHERE channel='ws' AND state='delivered'), count(*) FILTER (WHERE channel='push')
		FROM alert_deliveries WHERE alert_id = $1`, id).Scan(&wsRows, &pushRows); err != nil || wsRows != 2 || pushRows != 2 {
		t.Fatalf("deliveries ws=%d push=%d err=%v, want 2/2", wsRows, pushRows, err)
	}

	// Listing: the sender and both circle mates see it (with position), strangers do not.
	for _, n := range []string{"A", "B", "C"} {
		it, ok := e.list(n)[id]
		if !ok || it.Lat == nil || *it.Lat != 1.5 {
			t.Fatalf("%s list item %+v (present %v)", n, it, ok)
		}
	}
	for _, n := range []string{"D", "E", "P"} {
		if _, ok := e.list(n)[id]; ok {
			t.Fatalf("stranger %s sees the alert", n)
		}
	}

	// Detail: the sender and an admin of a circle the sender is in; not plain
	// members, not strangers.
	e.mustCode("A", "GET", "/alerts/"+id, nil, 200)
	detail := e.mustCode("C", "GET", "/alerts/"+id, nil, 200)
	for _, d := range detail["deliveries"].([]any) {
		if rid := d.(map[string]any)["recipient_user_id"]; rid == e.ids["B"] {
			t.Fatalf("C (not in a circle with B) sees B's delivery row: %v", d)
		}
	}
	for _, n := range []string{"B", "D", "E"} {
		e.mustCode(n, "GET", "/alerts/"+id, nil, 404)
	}

	// Acknowledge: circle mates yes, sender no, strangers 404.
	e.frames("A", "alert_ack")
	e.mustCode("B", "POST", "/alerts/"+id+"/ack", nil, 200)
	if fs := e.frames("A", "alert_ack"); len(fs) != 1 {
		t.Fatalf("sender got %d ack frames", len(fs))
	}
	e.mustCode("A", "POST", "/alerts/"+id+"/ack", nil, 400)
	e.mustCode("D", "POST", "/alerts/"+id+"/ack", nil, 404)
	e.mustCode("D", "POST", "/alerts/"+id+"/resolve", nil, 404)
	e.mustCode("B", "POST", "/alerts/"+id+"/resolve", nil, 404)

	// Help and check-in work the same way.
	e.mustCode("A", "POST", "/alerts/help", map[string]any{}, 201)
	e.mustCode("A", "POST", "/alerts/check-in", map[string]any{}, 201)
	e.waitFanouts(3)

	// Resolve: the circle mates hear "is safe".
	e.mustCode("A", "POST", "/alerts/"+id+"/resolve", nil, 200)
	deadline := time.Now().Add(5 * time.Second)
	for {
		safe := 0
		e.push.mu.Lock()
		for _, n := range e.push.sent {
			if strings.Contains(n.Title, "is safe") {
				safe++
			}
		}
		e.push.mu.Unlock()
		if safe == 2 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("resolved push reached %d people, want 2", safe)
		}
		time.Sleep(20 * time.Millisecond)
	}
	if fs := e.frames("C", "alert"); len(fs) < 1 || fs[len(fs)-1]["status"] != "resolved" {
		t.Fatalf("C did not get the resolved frame: %v", fs)
	}

	// Removal ends access: B is removed from Trip and no longer sees or acks it.
	e.mustCode("A", "DELETE", "/circles/"+c1+"/members/"+e.ids["B"], nil, 200)
	if _, ok := e.list("B")[id]; ok {
		t.Fatal("removed member still lists the alert")
	}
	e.mustCode("B", "POST", "/alerts/"+id+"/ack", nil, 404)
	// C leaves Work by removal too: C loses detail access.
	e.mustCode("C", "DELETE", "/circles/"+c2+"/members/"+e.ids["A"], nil, 200)
	e.mustCode("C", "GET", "/alerts/"+id, nil, 404)
}

func TestAlertPositionOnlyThroughCirclesAllowedToHoldIt(t *testing.T) {
	e := newAlertCircleEnv(t)
	c1 := e.createCircle("A", "Normal", "B")
	c2 := e.createCircle("C", "Private", "A")
	if _, err := e.pool.Exec(context.Background(), `UPDATE circles SET e2ee_mode = 'private', e2ee_epoch = 1 WHERE id = $1`, c2); err != nil {
		t.Fatal(err)
	}
	e.connect("B", c1)
	e.connect("C", c2)
	sos := e.mustCode("A", "POST", "/alerts/sos", map[string]any{"lat": 1.5, "lon": 2.5}, 201)
	id := sos["id"].(string)
	if sos["position_withheld"] != true {
		t.Fatal("a private recipient circle must report position_withheld so the phone seals it")
	}
	e.waitFanouts(1)
	if fs := e.frames("B", "alert"); len(fs) != 1 || fs[0]["lat"] != 1.5 {
		t.Fatalf("B (normal circle) frames %v", fs)
	}
	if fs := e.frames("C", "alert"); len(fs) != 1 || fs[0]["lat"] != nil || fs[0]["position_withheld"] != true {
		t.Fatalf("C (private circle) frames %v", fs)
	}
	if it := e.list("B")[id]; it.Lat == nil {
		t.Fatal("B should see the position")
	}
	if it, ok := e.list("C")[id]; !ok || it.Lat != nil || it.Lon != nil {
		t.Fatalf("C must see the alert without a position: %+v %v", it, ok)
	}

	// Only private circles: nothing stored at all.
	e.mustCode("A", "DELETE", "/circles/"+c1+"?force=true", nil, 200)
	sos2 := e.mustCode("A", "POST", "/alerts/help", map[string]any{"lat": 1.5, "lon": 2.5}, 201)
	var lat *float64
	if err := e.pool.QueryRow(context.Background(), `SELECT lat FROM alerts WHERE id = $1`, sos2["id"]).Scan(&lat); err != nil || lat != nil {
		t.Fatalf("private-only alert stored lat %v (%v)", lat, err)
	}
	e.waitFanouts(2)
}

func TestAlertHistoryNotOpenedToLaterJoiners(t *testing.T) {
	e := newAlertCircleEnv(t)
	c1 := e.createCircle("A", "Trip", "B")
	ctx := context.Background()
	mk := func(status string) string {
		var id string
		if err := e.pool.QueryRow(ctx, `
			INSERT INTO alerts (user_id, type, status, share_token, created_at)
			VALUES ($1, 'sos', $2, $3, now() - interval '1 hour') RETURNING id`,
			e.ids["A"], status, fmt.Sprintf("hist%d", time.Now().UnixNano())).Scan(&id); err != nil {
			t.Fatal(err)
		}
		return id
	}
	old, live := mk("resolved"), mk("active")
	inv := e.mustCode("A", "POST", "/circles/"+c1+"/invites", map[string]any{}, 201)
	e.mustCode("E", "POST", "/circles/join", map[string]string{"code": inv["code"].(string)}, 200)
	seen := e.list("E")
	if _, ok := seen[old]; ok {
		t.Fatal("a later joiner sees a resolved alert from before they joined")
	}
	if _, ok := seen[live]; !ok {
		t.Fatal("a later joiner must see an alert that is still active")
	}
	e.mustCode("E", "POST", "/alerts/"+old+"/ack", nil, 404)
	e.mustCode("E", "POST", "/alerts/"+live+"/ack", nil, 200)
	if _, ok := e.list("B")[old]; !ok {
		t.Fatal("a long-standing member sees the history")
	}
	// An ended circle no longer links anyone.
	if _, err := e.pool.Exec(ctx, `UPDATE circles SET ended_at = now() WHERE id = $1`, c1); err != nil {
		t.Fatal(err)
	}
	if _, ok := e.list("B")[live]; ok {
		t.Fatal("an ended circle still exposes alerts")
	}
}

// A user with a legacy family AND app circles: family members and circle mates
// are each reached once, even when they are in both.
func TestFamilyAndCircleRecipientsDeduplicated(t *testing.T) {
	e := newAlertCircleEnv(t)
	ctx := context.Background()
	var fam string
	if err := e.pool.QueryRow(ctx, `INSERT INTO families (name) VALUES ('fam') RETURNING id`).Scan(&fam); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_, _ = e.pool.Exec(context.Background(), `UPDATE users SET family_id = NULL WHERE family_id = $1`, fam)
		_, _ = e.pool.Exec(context.Background(), `DELETE FROM families WHERE id = $1`, fam)
	})
	for _, n := range []string{"A", "B", "D"} {
		if _, err := e.pool.Exec(ctx, `UPDATE users SET family_id = $1, role = 'member' WHERE id = $2`, fam, e.ids[n]); err != nil {
			t.Fatal(err)
		}
	}
	c1 := e.createCircle("A", "Trip", "B", "C") // B in both, C circle only
	e.devices("B", "C", "D", "E")
	e.connect("B", fam, c1)
	sos := e.mustCode("A", "POST", "/alerts/sos", map[string]any{}, 201)
	e.waitFanouts(1)
	if got := e.pushedTo(); got["B"] != 1 || got["C"] != 1 || got["D"] != 1 || got["E"] != 0 {
		t.Fatalf("push %v, want B, C, D once each", got)
	}
	if fs := e.frames("B", "alert"); len(fs) != 1 {
		t.Fatalf("B in family and circle got %d frames, want 1", len(fs))
	}
	var stored *string
	_ = e.pool.QueryRow(ctx, `SELECT family_id::text FROM alerts WHERE id = $1`, sos["id"]).Scan(&stored)
	if stored == nil || *stored != fam {
		t.Fatalf("legacy family not recorded on the alert: %v", stored)
	}
	for _, n := range []string{"B", "C", "D"} {
		if _, ok := e.list(n)[sos["id"].(string)]; !ok {
			t.Fatalf("%s does not list the alert", n)
		}
	}
	if _, ok := e.list("E")[sos["id"].(string)]; ok {
		t.Fatal("stranger lists the alert")
	}
}

// Low-battery and similar "sharers" pushes used to stop at users with no
// family; they now go to the circle mates the person shares with.
func TestSharerNotificationsReachCircleOnlyMates(t *testing.T) {
	e := newAlertCircleEnv(t)
	e.createCircle("A", "Trip", "B")
	e.createCircle("D", "Other", "E")
	e.devices("B", "D", "E")
	sent, _ := e.srv.notifySharers(context.Background(), e.ids["A"], "low", "battery", "", "")
	if got := e.pushedTo(); sent != 1 || got["B"] != 1 || got["D"] != 0 || got["E"] != 0 {
		t.Fatalf("sent %d, push %v, want B only", sent, got)
	}
}
