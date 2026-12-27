package handlers

import (
	"context"
	"fmt"
	"strings"
	"testing"
	"time"
)

// "recipients" and the message in the answers to a sender: they must never
// claim that someone was told when nobody can be. Needs TEST_DATABASE_URL.

func (e *alertCircleEnv) wantRecipients(what string, m map[string]any, n int, says string) {
	e.t.Helper()
	msg, _ := m["message"].(string)
	if m["recipients"] != float64(n) || !strings.Contains(msg, says) || !strings.Contains(msg, "Emergency services were not contacted") {
		e.t.Fatalf("%s: recipients %v, message %q; want %d and %q", what, m["recipients"], msg, n, says)
	}
}

const (
	saysNobody = "nobody was told"
	saysCircle = "circle is being notified"
)

func TestAlertAnswerCountsRecipients(t *testing.T) {
	e := newAlertCircleEnv(t)
	c1 := e.createCircle("A", "Trip")
	e.createCircle("D", "Other", "E") // strangers never count
	for _, path := range []string{"/alerts/sos", "/alerts/help", "/alerts/check-in"} {
		e.wantRecipients("alone "+path, e.mustCode("A", "POST", path, map[string]any{}, 201), 0, saysNobody)
	}
	join := func(who string) {
		t.Helper()
		inv := e.mustCode("A", "POST", "/circles/"+c1+"/invites", map[string]any{}, 201)
		e.mustCode(who, "POST", "/circles/join", map[string]string{"code": inv["code"].(string)}, 200)
	}
	join("B")
	join("C")
	e.createCircle("A", "Second", "B") // B in two circles counts once
	first := e.mustCode("A", "POST", "/alerts/sos", map[string]any{"client_id": "one"}, 201)
	e.wantRecipients("two mates", first, 2, saysCircle)
	e.wantRecipients("replay", e.mustCode("A", "POST", "/alerts/sos", map[string]any{"client_id": "one"}, 200), 2, saysCircle)

	// A family member outside the circles counts too.
	ctx := context.Background()
	var fam string
	if err := e.pool.QueryRow(ctx, `INSERT INTO families (name) VALUES ('aud') RETURNING id`).Scan(&fam); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_, _ = e.pool.Exec(ctx, `UPDATE users SET family_id = NULL WHERE family_id = $1`, fam)
		_, _ = e.pool.Exec(ctx, `DELETE FROM families WHERE id = $1`, fam)
	})
	if _, err := e.pool.Exec(ctx, `UPDATE users SET family_id = $1 WHERE id = ANY($2::uuid[])`, fam, []string{e.ids["A"], e.ids["B"], e.ids["P"]}); err != nil {
		t.Fatal(err)
	}
	e.wantRecipients("family and mates", e.mustCode("A", "POST", "/alerts/help", map[string]any{}, 201), 3, saysCircle)
	e.waitFanouts(5)
}

func TestAlertAnswerCountsEmergencyContactsOnlyWhenTexted(t *testing.T) {
	e := newAlertCircleEnv(t)
	e.createCircle("A", "Solo")
	for i := 0; i < 5; i++ {
		if _, err := e.pool.Exec(context.Background(), `INSERT INTO emergency_contacts (user_id, name, phone, phone_digits) VALUES ($1,$2,$3,$4)`,
			e.ids["A"], fmt.Sprintf("Contact %d", i), fmt.Sprintf("+1415555010%d", i), fmt.Sprintf("1415555010%d", i)); err != nil {
			t.Fatal(err)
		}
	}
	e.wantRecipients("SMS not set up", e.mustCode("A", "POST", "/alerts/sos", map[string]any{}, 201), 0, saysNobody)
	e.waitFanouts(1)
	texts := &fakeSMS{}
	e.srv.SMS = texts
	e.wantRecipients("help texts nobody", e.mustCode("A", "POST", "/alerts/help", map[string]any{}, 201), 0, saysNobody)
	e.waitFanouts(2)
	// At most SMSMaxRecipients (3) are texted.
	e.wantRecipients("SOS", e.mustCode("A", "POST", "/alerts/sos", map[string]any{}, 201), 3, "emergency contacts are being texted")
	e.waitFanouts(3)
	texts.mu.Lock()
	bodies := append([]string(nil), texts.bodies...)
	texts.mu.Unlock()
	if len(bodies) != 3 {
		t.Fatalf("texted %d contacts, want 3", len(bodies))
	}
	for _, b := range bodies {
		if strings.Contains(b, "family") || strings.Contains(b, "notified") {
			t.Fatalf("text claims that someone else was told: %q", b)
		}
	}
	// The daily ceiling is used up: nobody can be texted any more.
	e.srv.AlertCfg.SenderSMSPerDay = 3
	e.wantRecipients("over the limit", e.mustCode("A", "POST", "/alerts/sos", map[string]any{}, 201), 0, saysNobody)
	e.waitFanouts(4)
}

// A count that fails leaves the number out and claims nothing.
func TestAlertAnswerWithoutACount(t *testing.T) {
	e := newAlertCircleEnv(t)
	e.createCircle("A", "Trip", "B")
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	n, msg := e.srv.alertAudience(ctx, alertRow{UserID: e.ids["A"], Type: alertSOS})
	if n != nil || strings.Contains(msg, "notified") || strings.Contains(msg, "nobody") {
		t.Fatalf("alert: %v %q", n, msg)
	}
	n, msg = e.srv.crashRecipients(ctx, e.ids["A"], e.ids["A"])
	if n != nil || strings.Contains(msg, "being told") || strings.Contains(msg, "Nobody") {
		t.Fatalf("crash: %v %q", n, msg)
	}
}

func TestCrashAnswerCountsOnlyPeopleWhoAreTold(t *testing.T) {
	e := newAlertCircleEnv(t)
	ctx := context.Background()
	if err := e.srv.EnsureCrashSchema(ctx); err != nil {
		t.Fatal(err)
	}
	if err := e.srv.EnsureNotificationSchema(ctx); err != nil {
		t.Fatal(err)
	}
	e.rt.Post("/crash-alerts", e.srv.PostCrashAlert)
	e.srv.auditHook = nil // the answer reads the real crash.detected entries
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := e.pool.Exec(ctx, q, args...); err != nil {
			t.Fatal(err)
		}
	}
	announced := make(chan struct{}, 10)
	e.srv.crashAnnouncedHook = func() { announced <- struct{}{} }
	// crash reports a crash and, for a new one, waits for its announcement: the
	// next step changes who may be told.
	crash := func(want int) map[string]any {
		t.Helper()
		m := e.mustCode("A", "POST", "/crash-alerts", map[string]any{"peak_g": 6.0, "speed_before_mps": 20.0}, want)
		if want == 201 {
			select {
			case <-announced:
			case <-time.After(10 * time.Second):
				t.Fatal("the crash report was never handled")
			}
		}
		return m
	}
	fresh := func() { t.Helper(); exec(`DELETE FROM crash_events WHERE user_id = $1`, e.ids["A"]) }
	const none, told = "Nobody could be told", "circle is being told"

	e.wantRecipients("in no circle", crash(201), 0, none)
	fresh()
	c1 := e.createCircle("A", "Trip", "B", "C")
	e.createCircle("D", "Other", "E")
	e.devices("B", "C", "D")

	// Paused, or not sharing: nobody is told, and the answer says so.
	exec(`INSERT INTO sharing_pauses (user_id, paused_until) VALUES ($1, now() + interval '1 hour')`, e.ids["A"])
	e.wantRecipients("paused", crash(201), 0, none)
	fresh()
	exec(`DELETE FROM sharing_pauses WHERE user_id = $1`, e.ids["A"])
	e.mustCode("A", "PUT", "/circles/"+c1+"/sharing", map[string]bool{"enabled": false}, 200)
	e.wantRecipients("not sharing", crash(201), 0, none)
	if got := e.pushedTo(); len(got) != 0 {
		t.Fatalf("crash pushed to %v while not sharing", got)
	}
	fresh()
	e.mustCode("A", "PUT", "/circles/"+c1+"/sharing", map[string]bool{"enabled": true}, 200)

	exec(`INSERT INTO notification_prefs (user_id, safety_incidents) VALUES ($1, FALSE)`, e.ids["C"])
	e.wantRecipients("C muted crashes", crash(201), 1, told)
	e.wantRecipients("retry", crash(200), 1, told)
	if got := e.pushedTo(); len(got) != 1 || got["B"] != 1 {
		t.Fatalf("crash pushed to %v, want B once", got)
	}
	// Another crash report within minutes is not announced again.
	exec(`UPDATE crash_events SET occurred_at = now() - interval '5 minutes' WHERE user_id = $1`, e.ids["A"])
	e.wantRecipients("second crash", crash(201), 1, "not told again")

	// The first report reached nobody (paused) and still keeps the next one
	// quiet: the answer must not say that the circle knows.
	fresh()
	exec(`INSERT INTO sharing_pauses (user_id, paused_until) VALUES ($1, now() + interval '1 hour')`, e.ids["A"])
	e.wantRecipients("paused again", crash(201), 0, none)
	exec(`DELETE FROM sharing_pauses WHERE user_id = $1`, e.ids["A"])
	exec(`UPDATE crash_events SET occurred_at = now() - interval '5 minutes', created_at = now() - interval '5 minutes' WHERE user_id = $1`, e.ids["A"])
	e.wantRecipients("repeat of an unheard crash", crash(201), 0, "Nobody was told")
	if got := e.pushedTo(); len(got) != 1 || got["B"] != 1 {
		t.Fatalf("crash pushed to %v, want only the earlier push to B", got)
	}
}
