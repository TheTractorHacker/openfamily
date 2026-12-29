package handlers

import (
	"context"
	"os"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/trips"
	"github.com/jackc/pgx/v5/pgxpool"
)

// The readers of stored points (history, export, trips, trip worker) work out
// once per user which circles the server may read, instead of asking for every
// point (circles.ServerReadableIDsSQL). These tests compare each reader with
// the per-point rule, e2ee_member_server_ok, and with fixed expectations.
// They need TEST_DATABASE_URL.

const perPointRuleSQL = `(l.e2ee_circle_id IS NULL OR e2ee_member_server_ok(l.e2ee_circle_id, d.user_id))`

type readableEnv struct {
	*srvEnv
	base time.Time
	n    int
	devs map[string]string
}

func newReadableEnv(t *testing.T, e *srvEnv) *readableEnv {
	e.route("GET", "/export/{id}", e.srv.AdminExportMemberHistory)
	e.srv.AdminLocationAccess = true
	r := &readableEnv{srvEnv: e, base: time.Now().UTC().Truncate(time.Minute).Add(-3 * time.Hour), devs: map[string]string{}}
	for _, u := range []string{"A", "B", "C", "D", "E"} {
		var id string
		if err := e.pool.QueryRow(context.Background(), `INSERT INTO devices (user_id, platform) VALUES ($1,'android') RETURNING id::text`, e.ids[u]).Scan(&id); err != nil {
			t.Fatal(err)
		}
		r.devs[u] = id
	}
	return r
}

// add stores a point of user tagged with circle (nil: untagged), one minute
// after the previous one, and returns its time in the form the readers are
// compared in.
func (r *readableEnv) add(user string, circle any) string {
	r.t.Helper()
	r.n++
	ts := r.base.Add(time.Duration(r.n) * time.Minute)
	r.locAt(r.devs[user], ts, 50+float64(r.n)*1e-6, circle)
	return ts.Format(time.RFC3339)
}

// check compares every reader with want, and want with the per-point rule.
func (r *readableEnv) check(user string, want ...string) {
	r.t.Helper()
	ctx := context.Background()
	uid, from, to := r.ids[user], r.base, r.base.Add(3*time.Hour)
	same := func(reader string, got []string) {
		r.t.Helper()
		if !slices.Equal(got, want) {
			r.t.Errorf("%s of %s: got %v, want %v", reader, user, got, want)
		}
	}

	rows, err := r.pool.Query(ctx, `SELECT l.ts FROM locations l JOIN devices d ON d.id = l.device_id
		WHERE d.user_id = $1 AND l.ts >= $2 AND l.ts < $3 AND `+perPointRuleSQL+` ORDER BY l.ts`, uid, from, to)
	if err != nil {
		r.t.Fatal(err)
	}
	var rule []string
	for rows.Next() {
		var ts time.Time
		if err := rows.Scan(&ts); err != nil {
			r.t.Fatal(err)
		}
		rule = append(rule, ts.UTC().Format(time.RFC3339))
	}
	if err := rows.Err(); err != nil {
		r.t.Fatal(err)
	}
	same("per-point rule", rule)

	hist, err := r.srv.loadHistoryPoints(ctx, uid, from, to)
	if err != nil {
		r.t.Fatal(err)
	}
	var got []string
	for _, p := range hist {
		got = append(got, p.TS.UTC().Format(time.RFC3339))
	}
	same("history", got)

	route, err := trips.NewStore(r.pool).Route(ctx, trips.Row{UserID: uid, StartedAt: from, EndedAt: to}, 1000)
	if err != nil {
		r.t.Fatal(err)
	}
	got = nil
	for _, p := range route {
		got = append(got, p.TS.UTC().Format(time.RFC3339))
	}
	same("trip loading", got)

	code, _, raw := r.do("A", "GET", "/export/"+uid+"?format=csv&from="+from.Format(time.RFC3339)+"&to="+to.Format(time.RFC3339), nil)
	if code != 200 {
		r.t.Fatalf("export of %s: %d %s", user, code, raw)
	}
	got = nil
	for _, line := range strings.Split(strings.TrimSpace(string(raw)), "\r\n")[1:] {
		got = append(got, strings.SplitN(line, ",", 2)[0])
	}
	same("export", got)
}

// checkWorker compares the users the trip worker selects with want (among this
// test's users) and with the per-point rule (among all users).
func (r *readableEnv) checkWorker(why string, want ...string) {
	r.t.Helper()
	ctx := context.Background()
	picked, err := trips.NewStore(r.pool).UsersWithNewPoints(ctx, r.base, 100000)
	if err != nil {
		r.t.Fatal(err)
	}
	var got, names, rule []string
	for _, p := range picked {
		got = append(got, p.ID)
		for n, id := range r.ids {
			if id == p.ID {
				names = append(names, n)
			}
		}
	}
	rows, err := r.pool.Query(ctx, `SELECT u.id::text FROM users u LEFT JOIN trip_watermarks w ON w.user_id = u.id
		WHERE EXISTS (SELECT 1 FROM devices d JOIN locations l ON l.device_id = d.id
			WHERE d.user_id = u.id AND l.ts > COALESCE(w.last_point_at, $1::timestamptz) AND `+perPointRuleSQL+`)`, r.base)
	if err != nil {
		r.t.Fatal(err)
	}
	for rows.Next() {
		var id string
		if err := rows.Scan(&id); err != nil {
			r.t.Fatal(err)
		}
		rule = append(rule, id)
	}
	if err := rows.Err(); err != nil {
		r.t.Fatal(err)
	}
	slices.Sort(got)
	slices.Sort(names)
	slices.Sort(rule)
	if !slices.Equal(got, rule) {
		r.t.Errorf("%s: worker selects %d users, the per-point rule %d", why, len(got), len(rule))
	}
	if !slices.Equal(names, want) {
		r.t.Errorf("%s: worker selects %v, want %v", why, names, want)
	}
}

func (r *readableEnv) watermark(user string) {
	r.t.Helper()
	at := r.base.Add(time.Duration(r.n) * time.Minute)
	r.sql(`INSERT INTO trip_watermarks (user_id, processed_until, last_point_at) VALUES ($1, $2, $2)
		ON CONFLICT (user_id) DO UPDATE SET processed_until = $2, last_point_at = $2`, r.ids[user], at)
}

// A and B: server lane. C: phone lane. B and C are also in a normal circle with
// D, and B in a second private circle the server cannot read. E is in no circle.
func TestReadableCirclesMatchThePerPointRule(t *testing.T) {
	r := newReadableEnv(t, readyLanes(t))
	normal := r.createCircle("D", "Normal", "B", "C")
	second := r.createCircle("A", "Second", "B")
	r.sql(`UPDATE circles SET e2ee_mode = 'private', e2ee_epoch = 1 WHERE id = $1`, second)

	r.checkWorker("no points")
	a := []string{r.add("A", r.circle), r.add("A", nil), r.add("A", r.circle)}
	r.add("A", second)

	b := []string{r.add("B", r.circle)}
	r.add("B", second)
	b = append(b, r.add("B", nil), r.add("B", r.circle))
	r.add("B", normal) // the tag names a private circle only; a normal circle's points have none

	r.add("C", r.circle)
	r.checkWorker("C has only a point the server may not read", "A", "B")
	c := []string{r.add("C", nil)}
	r.add("C", r.circle)

	d := []string{r.add("D", nil), r.add("D", nil)}
	r.add("E", r.circle) // not a member

	r.check("A", a...)
	r.check("B", b...)
	r.check("C", c...)
	r.check("D", d...)
	r.check("E")
	r.checkWorker("first pass", "A", "B", "C", "D")

	for _, u := range []string{"A", "B", "C", "D"} {
		r.watermark(u)
	}
	r.checkWorker("nothing after the watermarks")
	r.add("A", r.circle)
	r.add("B", second)
	r.add("C", r.circle)
	r.checkWorker("only A has a readable new point", "A")
	r.add("B", nil)
	r.checkWorker("B has an untagged new point", "A", "B")

	// B leaves the private circle. Leaving deletes the copies, so put a tagged
	// point back: it must stay hidden, the untagged ones stay readable.
	r.mustCode("A", "DELETE", "/circles/"+r.circle+"/members/"+r.ids["B"], nil, 200)
	r.watermark("B")
	untagged := []string{b[1], r.lastUntagged("B")}
	r.add("B", r.circle)
	r.check("B", untagged...)
	r.checkWorker("a left member's tagged point is not new", r.stillReadable("A")...)
}

func (r *readableEnv) lastUntagged(user string) string {
	r.t.Helper()
	var ts time.Time
	if err := r.pool.QueryRow(context.Background(), `SELECT max(ts) FROM locations WHERE device_id = $1 AND e2ee_circle_id IS NULL`, r.devs[user]).Scan(&ts); err != nil {
		r.t.Fatal(err)
	}
	return ts.UTC().Format(time.RFC3339)
}

// stillReadable is user when the server may still read them in the private
// circle: a removal pauses server assistance until the key is renewed.
func (r *readableEnv) stillReadable(user string) []string {
	if r.count(`SELECT count(*) WHERE e2ee_member_server_ok($1::uuid, $2::uuid)`, r.circle, r.ids[user]) == 1 {
		return []string{user}
	}
	return nil
}

// The older trusted-server circles use the other branch of the rule.
func TestReadableCirclesMatchThePerPointRuleInATrustedServerCircle(t *testing.T) {
	r := newReadableEnv(t, readyEnv(t))
	var want = map[string][]string{}
	for _, u := range []string{"A", "B", "C"} {
		want[u] = []string{r.add(u, r.circle), r.add(u, nil)}
	}
	r.add("E", r.circle) // not a member
	want["E"] = []string{r.add("E", nil)}
	for _, u := range []string{"A", "B", "C", "E"} {
		r.check(u, want[u]...)
	}
	r.checkWorker("trusted server circle", "A", "B", "C", "E")
}

// The rule takes milliseconds, so no reader may run it once per point.
func TestReadableCirclesAreNotCheckedPerPoint(t *testing.T) {
	r := newReadableEnv(t, readyLanes(t))
	const points = 60
	for range points {
		r.add("A", r.circle)
	}
	r.add("C", r.circle)

	ctx := context.Background()
	cfg, err := pgxpool.ParseConfig(os.Getenv("TEST_DATABASE_URL"))
	if err != nil {
		t.Fatal(err)
	}
	// One connection: function statistics are gathered per connection.
	cfg.MaxConns = 1
	cfg.ConnConfig.RuntimeParams["track_functions"] = "all"
	pool, err := pgxpool.NewWithConfig(ctx, cfg)
	if err != nil {
		t.Fatal(err)
	}
	defer pool.Close()
	if err := pool.Ping(ctx); err != nil {
		t.Skipf("cannot count function calls: %v", err)
	}
	calls := func() (n int) {
		t.Helper()
		if _, err := pool.Exec(ctx, `SELECT pg_stat_force_next_flush()`); err != nil {
			t.Fatal(err)
		}
		if err := pool.QueryRow(ctx, `SELECT COALESCE(pg_stat_get_function_calls('e2ee_member_server_ok(uuid,uuid)'::regprocedure), 0)`).Scan(&n); err != nil {
			t.Fatal(err)
		}
		return n
	}
	measure := func(f func()) int { before := calls(); f(); return calls() - before }

	// The counter works: the per-point rule is called for each point.
	from, to := r.base, r.base.Add(3*time.Hour)
	if n := measure(func() {
		var c int
		if err := pool.QueryRow(ctx, `SELECT count(*) FROM locations l JOIN devices d ON d.id = l.device_id WHERE d.user_id = $1 AND `+perPointRuleSQL, r.ids["A"]).Scan(&c); err != nil {
			t.Fatal(err)
		}
	}); n < points {
		t.Fatalf("the counter saw %d calls, want at least %d", n, points)
	}

	srv := &Server{Pool: pool, hub: newHub()}
	if n := measure(func() {
		if p, err := srv.loadHistoryPoints(ctx, r.ids["A"], from, to); err != nil || len(p) != points {
			t.Fatalf("history: %d points, %v", len(p), err)
		}
	}); n != 1 {
		t.Errorf("history checked the rule %d times, want once (one circle)", n)
	}
	st := trips.NewStore(pool)
	if n := measure(func() {
		if p, err := st.Route(ctx, trips.Row{UserID: r.ids["A"], StartedAt: from, EndedAt: to}, 1000); err != nil || len(p) != points {
			t.Fatalf("trip loading: %d points, %v", len(p), err)
		}
	}); n != 1 {
		t.Errorf("trip loading checked the rule %d times, want once (one circle)", n)
	}
	worker := func() int {
		return measure(func() {
			if _, err := st.UsersWithNewPoints(ctx, r.base, 100000); err != nil {
				t.Fatal(err)
			}
		})
	}
	n := worker()
	if memberships := r.count(`SELECT count(*) FROM circle_members`); n > memberships {
		t.Errorf("the trip worker checked the rule %d times for %d memberships", n, memberships)
	}
	// C's points are unreadable, so the worker looks at all of them. More points
	// must not mean more checks.
	for range points {
		r.add("C", r.circle)
	}
	if more := worker() - n; more >= points/2 {
		t.Errorf("the trip worker checked the rule %d more times after %d more points", more, points)
	}
}
