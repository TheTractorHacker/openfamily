package handlers

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

func TestLocationRequestGateQueuesCoalescesAndCoolsDown(t *testing.T) {
	gate := newLocationRequestGate(locationRequestCooldown)
	start := time.Date(2026, 8, 25, 12, 0, 0, 0, time.UTC)

	first := gate.reserve("member-1", "request-1", start)
	if first.status != "queued" || first.state.id != "request-1" {
		t.Fatalf("first decision = %#v, want queued request-1", first)
	}

	coalesced := gate.reserve("member-1", "request-2", start.Add(10*time.Second))
	if coalesced.status != "coalesced" || coalesced.state.id != "request-1" {
		t.Fatalf("second decision = %#v, want coalesced request-1", coalesced)
	}

	cooldown := gate.reserve("member-1", "request-3", start.Add(time.Minute))
	if cooldown.status != "cooldown" || cooldown.state.id != "request-1" {
		t.Fatalf("cooldown decision = %#v, want cooldown request-1", cooldown)
	}
	if cooldown.retryAfter != time.Minute {
		t.Fatalf("retryAfter = %s, want 1m", cooldown.retryAfter)
	}

	next := gate.reserve("member-1", "request-4", start.Add(2*time.Minute))
	if next.status != "queued" || next.state.id != "request-4" {
		t.Fatalf("post-cooldown decision = %#v, want queued request-4", next)
	}
}

func TestLocationRequestGateReleaseOnlyMatchingRequest(t *testing.T) {
	gate := newLocationRequestGate(locationRequestCooldown)
	now := time.Now()
	gate.reserve("member-1", "request-1", now)
	gate.release("member-1", "different")

	stillCoalesced := gate.reserve("member-1", "request-2", now)
	if stillCoalesced.status != "coalesced" {
		t.Fatalf("status = %q, want coalesced", stillCoalesced.status)
	}

	gate.release("member-1", "request-1")
	queued := gate.reserve("member-1", "request-3", now)
	if queued.status != "queued" || queued.state.id != "request-3" {
		t.Fatalf("decision after release = %#v, want queued request-3", queued)
	}
}

func TestRequestMemberLocationRequiresAuthentication(t *testing.T) {
	srv := &Server{}
	req := httptest.NewRequest(http.MethodPost, "/family/members/u1/location-request", nil)
	rec := httptest.NewRecorder()

	srv.RequestMemberLocation(rec, req)

	if rec.Code != http.StatusUnauthorized {
		t.Fatalf("status = %d, want %d", rec.Code, http.StatusUnauthorized)
	}
}

func TestLocationRequestCommandJSONContainsOnlyCommandMetadata(t *testing.T) {
	now := time.Date(2026, 8, 25, 12, 0, 0, 0, time.UTC)
	body, command, err := encodeLocationRequestCommand("abc123", now)
	if err != nil {
		t.Fatal(err)
	}
	if command.Type != "location_request" || command.ExpiresAt.Sub(command.RequestedAt) != 30*time.Second {
		t.Fatalf("unexpected command: %#v", command)
	}
	var payload map[string]any
	if err := json.Unmarshal(body, &payload); err != nil {
		t.Fatal(err)
	}
	if len(payload) != 4 {
		t.Fatalf("payload keys = %#v, want command metadata only", payload)
	}
	if payload["type"] != "location_request" || payload["request_id"] != "abc123" {
		t.Fatalf("unexpected payload: %#v", payload)
	}
}

// People in a circle made in the app have no legacy family. They can still be
// asked for a fresh fix by someone who shares a circle with them; a stranger and
// the caller themselves cannot.
func TestLocationRequestWorksForCircleOnlyMembers(t *testing.T) {
	e := newCircleEnv(t)
	e.rt.Post("/family/members/{id}/location-request", e.srv.RequestMemberLocation)
	e.createCircle("A", "Foleys", "B") // A and B share a circle; D is in none
	status := func(viewer, subject string) int {
		code, _, _ := e.do(viewer, "POST", "/family/members/"+e.ids[subject]+"/location-request", nil)
		return code
	}
	// The test server has no push transport, so a visible member answers 409 (no reachable device), never 404.
	if got := status("A", "B"); got != 409 {
		t.Fatalf("circle member: got %d, want 409 (visible, but no device)", got)
	}
	if got := status("D", "B"); got != 404 {
		t.Fatalf("stranger: got %d, want 404", got)
	}
	if got := status("A", "A"); got != 404 {
		t.Fatalf("self: got %d, want 404", got)
	}
}
