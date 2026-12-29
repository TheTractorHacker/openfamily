package handlers

import (
	"context"
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/TheTractorHacker/openfamily/backend/internal/auth"
	"github.com/TheTractorHacker/openfamily/backend/internal/models"
	"github.com/TheTractorHacker/openfamily/backend/internal/sms"
)

// Rules about who may act on an account: reset codes, invites, step-up and
// second-factor limits. Need TEST_DATABASE_URL.

const guardPassword = "a-long-old-password"

type guardEnv struct {
	*circleEnv
	push *fakePush
}

func newGuardEnv(t *testing.T) *guardEnv {
	e := &guardEnv{circleEnv: newCircleEnv(t), push: &fakePush{}}
	s := e.srv
	s.TM = auth.NewTokenManager("test-secret-at-least-32-bytes-long!", time.Minute, time.Hour)
	s.AuthLimit = sms.NewLimiter()
	s.Push = e.push
	// Every route that writes an email stores it in lower case, and sign-in and
	// reset look it up that way.
	for _, id := range e.ids {
		e.exec(`UPDATE users SET email = lower(email) WHERE id = $1`, id)
	}
	e.route("POST", "/auth/register", s.Register)
	e.route("POST", "/auth/login", s.Login)
	e.route("POST", "/auth/password/reset", s.ResetPassword)
	e.route("POST", "/auth/password/change", s.ChangePassword)
	e.route("PATCH", "/me/password", s.ChangeMyPassword)
	e.route("POST", "/auth/totp/enable", s.TOTPEnable)
	e.route("POST", "/family/members/{id}/reset-code", s.FamilyIssueResetCode)
	e.route("PATCH", "/family/members/{id}/role", s.UpdateMemberRole)
	e.route("POST", "/family/invites", s.CreateFamilyInvite)
	e.route("POST", "/family/join", s.JoinFamily)
	e.route("POST", "/family/leave", s.LeaveFamily)
	e.route("GET", "/invites/{code}/preview", s.InvitePreview)
	e.route("POST", "/admin/users", s.AdminCreateUser)
	e.route("POST", "/admin/users/{id}/reset-code", s.AdminIssueResetCode)
	e.route("PATCH", "/admin/users/{id}/password", s.AdminResetUserPassword)
	e.route("PATCH", "/admin/users/{id}", s.AdminUpdateUser)
	e.route("POST", "/admin/invites", s.AdminCreateInvite)
	return e
}

func (e *guardEnv) email(user string) string {
	var m string
	e.scan(&m, `SELECT email FROM users WHERE id = $1`, e.ids[user])
	return m
}

// signUp registers name with an invite code and remembers its id.
func (e *guardEnv) signUp(name, code string) {
	e.t.Helper()
	out := e.mustCode("", "POST", "/auth/register", map[string]string{
		"email": fmt.Sprintf("guard-%s-%d@example.com", strings.ToLower(name), time.Now().UnixNano()),
		"name":  name, "password": guardPassword, "invite_code": code}, 201)
	e.ids[name] = out["id"].(string)
}

func (e *guardEnv) familyInvite(user, role string) string {
	e.t.Helper()
	return e.mustCode(user, "POST", "/family/invites", map[string]any{"role": role, "max_uses": 5}, 201)["code"].(string)
}

func (e *guardEnv) resetCode(user, target string, want int) string {
	e.t.Helper()
	code, _ := e.mustCode(user, "POST", "/family/members/"+e.ids[target]+"/reset-code", nil, want)["code"].(string)
	return code
}

func (e *guardEnv) redeem(target, code, password string, want int) {
	e.t.Helper()
	e.mustCode("", "POST", "/auth/password/reset", map[string]string{"email": e.email(target), "code": code, "new_password": password}, want)
}

// waitPush waits for a push whose title contains text; pushes are sent in the
// background.
func (e *guardEnv) waitPush(text string) {
	e.t.Helper()
	for i := 0; i < 100; i++ {
		e.push.mu.Lock()
		for _, n := range e.push.sent {
			if strings.Contains(n.Title, text) {
				e.push.mu.Unlock()
				return
			}
		}
		e.push.mu.Unlock()
		time.Sleep(20 * time.Millisecond)
	}
	e.t.Fatalf("no push %q", text)
}

func (e *guardEnv) phone(user string) {
	e.t.Helper()
	e.exec(`INSERT INTO devices (user_id, platform, unifiedpush_endpoint) VALUES ($1::uuid, 'android', 'https://ntfy.example/' || $1::uuid::text)`, e.ids[user])
}

// ---- reset codes of family admins ------------------------------------------

func TestFamilyResetCodeOnlyForManagedChildren(t *testing.T) {
	e := newGuardEnv(t)
	fam := e.legacyFamily("Resets", "A", "B")
	childInvite := e.familyInvite("A", "child")
	e.signUp("Kid", childInvite)
	e.signUp("Adult", e.familyInvite("A", "member"))
	e.phone("Kid")

	t.Run("a child account created in the family", func(t *testing.T) {
		code := e.resetCode("A", "Kid", 201)
		e.waitPush("reset code created")
		e.redeem("Kid", code, "a-brand-new-password", 200)
		e.waitPush("password was changed")
	})
	t.Run("not another admin", func(t *testing.T) {
		e.exec(`UPDATE users SET role = 'admin' WHERE id = $1`, e.ids["B"])
		out := e.mustCode("B", "POST", "/family/members/"+e.ids["A"]+"/reset-code", nil, 403)
		if out["code"] != "server_admin_required" || !strings.Contains(out["error"].(string), "server") {
			t.Fatalf("the refusal must say who can help: %v", out)
		}
		// Taking the admin role away first changes nothing, whatever role follows.
		for _, role := range []string{"member", "child"} {
			e.mustCode("B", "PATCH", "/family/members/"+e.ids["A"]+"/role", map[string]string{"role": role}, 200)
			e.resetCode("B", "A", 403)
		}
		e.exec(`UPDATE users SET role = 'admin' WHERE id = $1`, e.ids["A"])
		e.exec(`UPDATE users SET role = 'member' WHERE id = $1`, e.ids["B"])
	})
	t.Run("not somebody who signed up as an adult", func(t *testing.T) {
		e.resetCode("A", "Adult", 403)
		e.mustCode("A", "PATCH", "/family/members/"+e.ids["Adult"]+"/role", map[string]string{"role": "child"}, 200)
		e.resetCode("A", "Adult", 403)
	})
	// A stopped being an admin above, which withdrew the invites A had made.
	e.mustCode("C", "POST", "/circles/join", map[string]string{"code": childInvite}, 400)
	childInvite = e.familyInvite("A", "child")
	t.Run("not an account that existed before it joined", func(t *testing.T) {
		e.mustCode("C", "POST", "/circles/join", map[string]string{"code": childInvite}, 200)
		var role string
		if e.scan(&role, `SELECT role FROM users WHERE id = $1`, e.ids["C"]); role != "child" {
			t.Fatalf("fixture: C is %q", role)
		}
		e.resetCode("A", "C", 403)
	})
	t.Run("not a child who is in a circle outside the family", func(t *testing.T) {
		e.signUp("Kid2", childInvite)
		e.resetCode("A", "Kid2", 201)
		other := e.createCircle("D", "Elsewhere")
		e.addMember(other, "Kid2")
		e.resetCode("A", "Kid2", 403)
	})
	t.Run("not a child who grew up, even when made a child again", func(t *testing.T) {
		e.signUp("Kid3", childInvite)
		for _, role := range []string{"member", "child"} {
			e.mustCode("A", "PATCH", "/family/members/"+e.ids["Kid3"]+"/role", map[string]string{"role": role}, 200)
		}
		e.resetCode("A", "Kid3", 403)
	})
	t.Run("not a platform admin, nor somebody outside the family", func(t *testing.T) {
		e.signUp("Kid4", childInvite)
		e.exec(`UPDATE users SET platform_admin = TRUE WHERE id = $1`, e.ids["Kid4"])
		e.resetCode("A", "Kid4", 404)
		e.resetCode("A", "E", 404)
		e.resetCode("B", "Kid", 403) // B is no admin
	})
	t.Run("an administrator creating the child in the family", func(t *testing.T) {
		out := e.mustCode("P", "POST", "/admin/users", map[string]string{"email": fmt.Sprintf("guard-prov-%d@example.com", time.Now().UnixNano()),
			"name": "Prov", "password": guardPassword, "role": "child", "family_id": fam}, 201)
		e.ids["Prov"] = out["id"].(string)
		e.resetCode("A", "Prov", 201)
	})
	t.Run("the server administrator can help everybody else", func(t *testing.T) {
		e.exec(`UPDATE users SET platform_admin = TRUE WHERE id = $1`, e.ids["P"])
		code := e.mustCode("P", "POST", "/admin/users/"+e.ids["Adult"]+"/reset-code", nil, 201)["code"].(string)
		e.redeem("Adult", code, "a-brand-new-password", 200)
	})
}

func TestFamilyResetCodeEndsWithTheRightToIssueIt(t *testing.T) {
	for name, change := range map[string]string{
		"issuer demoted": `UPDATE users SET role = 'member' WHERE id = $1`,
		"issuer left":    `UPDATE users SET family_id = NULL, role = 'member' WHERE id = $1`,
		"child grew up":  `UPDATE users SET role = 'member' WHERE id = $2`,
		"child left":     `UPDATE users SET family_id = NULL WHERE id = $2`,
	} {
		t.Run(name, func(t *testing.T) {
			e := newGuardEnv(t)
			e.legacyFamily("Late", "A")
			e.signUp("Kid", e.familyInvite("A", "child"))
			code := e.resetCode("A", "Kid", 201)
			// Both placeholders are used so that one statement shape fits all.
			e.exec(strings.Replace(change, "WHERE", "WHERE ($1::uuid IS NOT NULL AND $2::uuid IS NOT NULL) AND", 1), e.ids["A"], e.ids["Kid"])
			e.redeem("Kid", code, "a-brand-new-password", 400)
		})
	}
}

// Accounts from before the rule: only a certain case is taken over.
func TestManagedAccountsBackfill(t *testing.T) {
	e := newGuardEnv(t)
	fam := e.legacyFamily("Old", "A")
	invite := e.familyInvite("A", "child")
	for _, k := range []string{"Sure", "Demoted", "Unlogged", "Rejoined"} {
		e.srv.AuthLimit = sms.NewLimiter()
		e.signUp(k, invite)
		e.exec(`UPDATE users SET managed_by_family_id = NULL WHERE id = $1`, e.ids[k])
	}
	// E has been a child of the family for long, but came with an account.
	e.exec(`UPDATE users SET family_id = $2, role = 'child' WHERE id = $1`, e.ids["E"], fam)
	e.exec(`INSERT INTO audit_log (user_id, action, detail) VALUES ($1, 'auth.register', 'registered')`, e.ids["E"])
	e.exec(`INSERT INTO audit_log (user_id, action, detail) VALUES ($1, 'circle.role_change', $2)`, e.ids["A"], "changed role of user "+e.ids["Demoted"]+" to member")
	e.exec(`DELETE FROM audit_log WHERE user_id = $1`, e.ids["Unlogged"])
	e.exec(`UPDATE circle_members SET joined_at = now() + interval '1 second' WHERE user_id = $1`, e.ids["Rejoined"])

	up, err := os.ReadFile("../db/migrations/000433_account_takeover_guards.up.sql")
	if err != nil {
		t.Fatal(err)
	}
	// Only the statement under test, not the schema changes around it: other tests
	// may be using these tables.
	_, stmt, found := strings.Cut(string(up), "UPDATE users u SET managed_by_family_id")
	stmt, _, ended := strings.Cut(stmt, ";")
	if !found || !ended {
		t.Fatal("the migration no longer fills in managed_by_family_id")
	}
	e.exec("UPDATE users u SET managed_by_family_id" + stmt)
	for k, want := range map[string]bool{"Sure": true, "Demoted": false, "Unlogged": false, "Rejoined": false, "E": false} {
		var got bool
		if e.scan(&got, `SELECT managed_by_family_id IS NOT NULL FROM users WHERE id = $1`, e.ids[k]); got != want {
			t.Errorf("%s: managed %v, want %v", k, got, want)
		}
	}
}

// ---- password changes --------------------------------------------------------

func (e *guardEnv) turnOnTOTP(user string) (secret string) {
	e.t.Helper()
	secret = "JBSWY3DPEHPK3PXP"
	sealed, err := auth.SealSecret(e.srv.totpKey(), secret)
	if err != nil {
		e.t.Fatal(err)
	}
	e.exec(`UPDATE users SET totp_secret = $2, totp_enabled = TRUE, totp_last_step = 0 WHERE id = $1`, e.ids[user], sealed)
	return secret
}

func TestBothPasswordChangeRoutesFollowTheSameRules(t *testing.T) {
	for _, rt := range []struct {
		method, path string
		ok           int
	}{{"PATCH", "/me/password", 204}, {"POST", "/auth/password/change", 200}} {
		t.Run(rt.path, func(t *testing.T) {
			e := newGuardEnv(t)
			e.setPassword("A", guardPassword)
			secret := e.turnOnTOTP("A")
			e.exec(`INSERT INTO share_links (user_id, token_hash, expires_at) VALUES ($1::uuid, sha256($1::uuid::text::bytea), now() + interval '1 day')`, e.ids["A"])
			e.exec(`INSERT INTO passkey_credentials (user_id, credential_id, credential) VALUES ($1::uuid, decode(md5($1::uuid::text), 'hex'), '{}')`, e.ids["A"])
			body := map[string]string{"current_password": guardPassword, "new_password": "a-brand-new-password"}
			if out := e.mustCode("A", rt.method, rt.path, body, 400); !strings.Contains(out["error"].(string), "totp_code") {
				t.Fatalf("without a code: %v", out)
			}
			body["totp_code"] = "ZZZZZ-ZZZZZ"
			e.mustCode("A", rt.method, rt.path, body, 400)
			body["totp_code"] = mustCode(t, secret, time.Now())
			e.mustCode("A", rt.method, rt.path, body, rt.ok)
			var links, keys int
			e.scan(&links, `SELECT count(*) FROM share_links WHERE user_id = $1 AND revoked_at IS NULL`, e.ids["A"])
			e.scan(&keys, `SELECT count(*) FROM passkey_credentials WHERE user_id = $1`, e.ids["A"])
			if links != 0 {
				t.Error("public share links survive the change")
			}
			if keys != 1 {
				t.Error("an ordinary change must not remove passkeys")
			}
		})
	}
}

func TestResetCodeEndsWithTheCredentialsItWasIssuedFor(t *testing.T) {
	for name, change := range map[string]func(e *guardEnv){
		"PATCH /me/password": func(e *guardEnv) {
			e.mustCode("B", "PATCH", "/me/password", map[string]string{"current_password": guardPassword, "new_password": "the-second-password"}, 204)
		},
		"POST /auth/password/change": func(e *guardEnv) {
			e.mustCode("B", "POST", "/auth/password/change", map[string]string{"current_password": guardPassword, "new_password": "the-second-password"}, 200)
		},
		"administrator sets a password": func(e *guardEnv) {
			e.mustCode("P", "PATCH", "/admin/users/"+e.ids["B"]+"/password", map[string]string{"password": "the-second-password"}, 200)
		},
		"administrator changes the email": func(e *guardEnv) {
			e.mustCode("P", "PATCH", "/admin/users/"+e.ids["B"], map[string]string{"email": "new-" + e.email("B")}, 200)
		},
	} {
		t.Run(name, func(t *testing.T) {
			e := newGuardEnv(t)
			e.setPassword("B", guardPassword)
			e.exec(`UPDATE users SET platform_admin = TRUE WHERE id = $1`, e.ids["P"])
			code := e.mustCode("P", "POST", "/admin/users/"+e.ids["B"]+"/reset-code", nil, 201)["code"].(string)
			change(e)
			e.redeem("B", code, "the-third-password", 400)
		})
	}
}

func TestResetBySomebodyElseRemovesPasskeys(t *testing.T) {
	e := newGuardEnv(t)
	e.exec(`UPDATE users SET platform_admin = TRUE WHERE id = $1`, e.ids["P"])
	add := func(u string) {
		e.setPassword(u, guardPassword)
		e.exec(`INSERT INTO passkey_credentials (user_id, credential_id, credential) VALUES ($1::uuid, decode(md5($1::uuid::text), 'hex'), '{}')`, e.ids[u])
	}
	left := func(u string) (n int) {
		e.scan(&n, `SELECT count(*) FROM passkey_credentials WHERE user_id = $1`, e.ids[u])
		return n
	}
	add("B")
	code := e.mustCode("P", "POST", "/admin/users/"+e.ids["B"]+"/reset-code", nil, 201)["code"].(string)
	if left("B") != 1 {
		t.Fatal("issuing a code alone must not remove anything")
	}
	e.redeem("B", code, "a-brand-new-password", 200)
	if left("B") != 0 {
		t.Error("passkeys survive a reset with a code")
	}
	add("C")
	e.mustCode("P", "PATCH", "/admin/users/"+e.ids["C"]+"/password", map[string]string{"password": "a-brand-new-password"}, 200)
	if left("C") != 0 {
		t.Error("passkeys survive a reset by an administrator")
	}
	add("P")
	e.mustCode("P", "PATCH", "/admin/users/"+e.ids["P"]+"/password", map[string]string{"password": "a-brand-new-password"}, 200)
	if left("P") != 1 {
		t.Error("an administrator changing their own password must keep their passkeys")
	}
}

// ---- invites -----------------------------------------------------------------

func TestInvitesEndWithTheAdminRightsOfTheirCreator(t *testing.T) {
	for name, lose := range map[string]func(e *guardEnv, fam string){
		"removed": func(e *guardEnv, fam string) {
			e.mustCode("A", "DELETE", "/circles/"+fam+"/members/"+e.ids["B"], nil, 200)
		},
		"left the circle": func(e *guardEnv, fam string) { e.mustCode("B", "DELETE", "/circles/"+fam+"/members/me", nil, 200) },
		"left the family": func(e *guardEnv, fam string) { e.mustCode("B", "POST", "/family/leave", nil, 200) },
		"demoted in circle": func(e *guardEnv, fam string) {
			e.mustCode("A", "PATCH", "/circles/"+fam+"/members/"+e.ids["B"], map[string]string{"role": "member"}, 200)
		},
		"demoted in family": func(e *guardEnv, fam string) {
			e.mustCode("A", "PATCH", "/family/members/"+e.ids["B"]+"/role", map[string]string{"role": "child"}, 200)
		},
		"account was deleted": func(e *guardEnv, fam string) { e.exec(`DELETE FROM users WHERE id = $1`, e.ids["B"]) },
	} {
		t.Run(name, func(t *testing.T) {
			e := newGuardEnv(t)
			fam := e.legacyFamily("Invites", "A", "B")
			e.exec(`UPDATE users SET role = 'admin' WHERE id = $1`, e.ids["B"])
			mine := e.familyInvite("B", "admin")
			circle := e.mustCode("B", "POST", "/circles/"+fam+"/invites", map[string]any{"role": "admin"}, 201)["code"].(string)
			others := e.familyInvite("A", "member")
			lose(e, fam)
			var n int
			if e.scan(&n, `SELECT count(*) FROM invite_codes WHERE code IN ($1, $2)`, mine, circle); n != 0 && name != "account was deleted" {
				t.Errorf("%d open invites are left", n)
			}
			e.mustCode("C", "POST", "/family/join", map[string]string{"code": mine}, 400)
			e.mustCode("C", "POST", "/circles/join", map[string]string{"code": circle}, 400)
			e.mustCode("C", "POST", "/circles/join", map[string]string{"code": others}, 200)
		})
	}
}

// The check at redemption stands on its own, for invites made before the rule or
// by a request that was under way when the rights ended.
func TestRedemptionChecksTheCreatorsRights(t *testing.T) {
	e := newGuardEnv(t)
	fam := e.legacyFamily("Check", "A", "B")
	n := 0
	invite := func(creator any) string {
		n++
		code := fmt.Sprintf("CHK%d%s", n, strings.ToUpper(strings.ReplaceAll(fam, "-", "")[:8]))
		e.exec(`INSERT INTO invite_codes (code, family_id, created_by, role, max_uses, expires_at) VALUES ($1, $2, $3, 'member', 5, now() + interval '1 day')`, code, fam, creator)
		return code
	}
	for who, creator := range map[string]any{"a plain member": e.ids["B"], "an outsider": e.ids["E"], "nobody": nil} {
		code := invite(creator)
		e.srv.AuthLimit = sms.NewLimiter()
		e.mustCode("C", "POST", "/circles/join", map[string]string{"code": code}, 400)
		e.mustCode("C", "POST", "/family/join", map[string]string{"code": code}, 400)
		e.mustCode("", "GET", "/invites/"+code+"/preview", nil, 404)
		if c, _, raw := e.do("", "POST", "/auth/register", map[string]string{"email": "x-" + code + "@example.com", "name": "X", "password": guardPassword, "invite_code": code}); c != 400 {
			t.Errorf("sign-up with an invite of %s: %d %s", who, c, raw)
		}
	}
	// A platform administrator may invite without being a member, and keeps that
	// right when leaving a circle.
	e.exec(`UPDATE users SET platform_admin = TRUE WHERE id = $1`, e.ids["P"])
	e.srv.AuthLimit = sms.NewLimiter()
	code := e.mustCode("P", "POST", "/admin/invites", map[string]any{"family_id": fam, "max_uses": 5}, 201)["code"].(string)
	e.exec(`INSERT INTO circle_members (circle_id, user_id, role) VALUES ($1, $2, 'admin')`, fam, e.ids["P"])
	e.exec(`DELETE FROM circle_members WHERE circle_id = $1 AND user_id = $2`, fam, e.ids["P"])
	e.mustCode("", "GET", "/invites/"+code+"/preview", nil, 200)
	e.mustCode("C", "POST", "/family/join", map[string]string{"code": code}, 200)
}

// A whole family may use the same invite at the same moment.
func TestSimultaneousJoinsWithOneInvite(t *testing.T) {
	const n = 8
	for name, path := range map[string]string{"circle route": "/circles/join", "family route": "/family/join", "sign-up": "/auth/register"} {
		t.Run(name, func(t *testing.T) {
			e := newGuardEnv(t)
			e.legacyFamily("Together", "A")
			code := e.mustCode("A", "POST", "/family/invites", map[string]any{"role": "member", "max_uses": n}, 201)["code"].(string)
			mail := func(i int) string {
				return fmt.Sprintf("together-%d-%s@example.com", i, strings.ToLower(code))
			}
			want := 201
			for i := 0; i < n; i++ {
				if path == "/auth/register" {
					break
				}
				want = 200
				var id string
				e.scan(&id, `INSERT INTO users (email, name, password_hash) VALUES ($1, 'J', 'x') RETURNING id`, mail(i))
				e.ids[fmt.Sprint("J", i)] = id
			}
			got := e.parallel(n, func(i int) int {
				if path == "/auth/register" {
					return e.status("", "POST", path, map[string]string{"email": mail(i), "name": "J", "password": guardPassword, "invite_code": code},
						map[string]string{"ip": fmt.Sprintf("198.51.100.%d", i+1)})
				}
				return e.status(fmt.Sprint("J", i), "POST", path, map[string]string{"code": code}, nil)
			})
			e.exec(`DELETE FROM users WHERE email LIKE $1`, "together-%-"+strings.ToLower(code)+"@example.com")
			if got[want] != n {
				t.Fatalf("answers %v, want %d times %d", got, n, want)
			}
		})
	}
}

func TestInvitePreviewCountsFailures(t *testing.T) {
	e := newGuardEnv(t)
	c := e.createCircle("A", "Preview")
	good := e.mustCode("A", "POST", "/circles/"+c+"/invites", map[string]any{}, 201)["code"].(string)
	for i := 0; i < inviteFailPerCode; i++ {
		e.mustCode("", "GET", "/invites/"+good+"/preview", nil, 200)
		e.mustCode("", "GET", "/invites/NQSUCH22/preview", nil, 404)
	}
	if !e.srv.AuthLimit.Exceeded(inviteGlobalKey, inviteFailPerCode, inviteFailGlobalWin) {
		t.Error("wrong codes are not counted for the server-wide brake")
	}
	e.mustCode("", "GET", "/invites/NQSUCH22/preview", nil, 429)
	e.mustCode("", "GET", "/invites/"+good+"/preview", nil, 200)
}

// ---- limits under parallel requests -------------------------------------------

// parallel sends n requests at once and counts the answers.
func (e *guardEnv) parallel(n int, send func(i int) int) map[int]int {
	var wg sync.WaitGroup
	var mu sync.Mutex
	got := map[int]int{}
	start := make(chan struct{})
	for i := 0; i < n; i++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			<-start
			c := send(i)
			mu.Lock()
			got[c]++
			mu.Unlock()
		}()
	}
	close(start)
	wg.Wait()
	return got
}

func (e *guardEnv) status(user, method, path string, body any, hdr map[string]string) int {
	b, _ := json.Marshal(body)
	req := httptest.NewRequest(method, path, strings.NewReader(string(b)))
	if user != "" {
		req.Header.Set("X-Test-User", e.ids[user])
	}
	for k, v := range hdr {
		if k == "ip" {
			req.RemoteAddr = v + ":1234"
			continue
		}
		req.Header.Set(k, v)
	}
	rec := httptest.NewRecorder()
	e.rt.ServeHTTP(rec, req)
	return rec.Code
}

func TestAttemptLimitsHoldForParallelRequests(t *testing.T) {
	const burst = 20
	e := newGuardEnv(t)
	e.setPassword("A", guardPassword)
	e.setPassword("B", guardPassword)
	sealed, _ := auth.SealSecret(e.srv.totpKey(), "JBSWY3DPEHPK3PXP")
	e.exec(`UPDATE users SET totp_secret = $2 WHERE id = $1`, e.ids["C"], sealed)
	mailA := e.email("A")
	wrong := func(i int) map[string]string {
		return map[string]string{"current_password": fmt.Sprintf("wrong-password-%d", i), "new_password": "a-brand-new-password"}
	}
	for _, c := range []struct {
		name string
		max  int
		bad  int
		send func(i int) int
	}{
		{"POST /auth/password/change", stepUpFailsPerUser, 400, func(i int) int { return e.status("A", "POST", "/auth/password/change", wrong(i), nil) }},
		{"PATCH /me/password", stepUpFailsPerUser, 400, func(i int) int { return e.status("B", "PATCH", "/me/password", wrong(i), nil) }},
		{"POST /auth/totp/enable", stepUpFailsPerUser, 400, func(i int) int {
			return e.status("C", "POST", "/auth/totp/enable", map[string]string{"code": "x"}, nil)
		}},
		{"POST /auth/password/reset", resetFailsPerKey, 400, func(i int) int {
			return e.status("", "POST", "/auth/password/reset", map[string]string{"email": mailA, "code": fmt.Sprintf("WRONG%d", i), "new_password": "a-brand-new-password"}, nil)
		}},
		{"POST /auth/login", loginPerEmail, 401, func(i int) int {
			return e.status("", "POST", "/auth/login", map[string]string{"email": mailA, "password": fmt.Sprintf("wrong-password-%d", i)}, nil)
		}},
	} {
		t.Run(c.name, func(t *testing.T) {
			got := e.parallel(burst, c.send)
			// Fewer can be possible only if a check failed for another reason.
			if got[c.bad] != c.max || got[429] != burst-c.max {
				t.Fatalf("answers %v, want %d checked and the rest refused", got, c.max)
			}
		})
	}
}

func TestSuccessfulStepUpUsesNoAttempt(t *testing.T) {
	e := newGuardEnv(t)
	e.setPassword("A", guardPassword)
	for i := 0; i < stepUpFailsPerUser*2; i++ {
		rec := httptest.NewRecorder()
		if !e.srv.stepUp(rec, httptest.NewRequest("POST", "/", nil), e.ids["A"], guardPassword, "") {
			t.Fatalf("step-up %d refused: %d %s", i, rec.Code, rec.Body)
		}
	}
}

// ---- second factor at sign-in ---------------------------------------------------

func TestSecondFactorGuessesAreSlowedForTheAccount(t *testing.T) {
	old := secondFactorDelay
	secondFactorDelay = 300 * time.Millisecond
	defer func() { secondFactorDelay = old }()
	e := newGuardEnv(t)
	e.setPassword("A", guardPassword)
	secret := e.turnOnTOTP("A")
	e.phone("A")
	mail := e.email("A")
	const install = "11112222-3333-4444-5555-666677778888"
	e.exec(`INSERT INTO refresh_sessions (jti, family_id, user_id, expires_at, client_key) VALUES ($1::uuid::text, $1::uuid::text, $1::uuid, now() + interval '1 day', $2)`, e.ids["A"], install)
	n := 0
	// Every request comes from another address, so that only the account counts.
	login := func(code string, hdr map[string]string) int {
		n++
		h := map[string]string{"ip": fmt.Sprintf("198.51.%d.%d", 100+n/250, n%250+1)}
		for k, v := range hdr {
			h[k] = v
		}
		return e.status("", "POST", "/auth/login", map[string]string{"email": mail, "password": guardPassword, "totp_code": code}, h)
	}
	// Asking for the code (no code sent) is not a guess.
	for i := 0; i < secondFactorFree+2; i++ {
		if c := login("", nil); c != 401 {
			t.Fatalf("no code: %d", c)
		}
	}
	wrong := "000000"
	for _, c := range []string{"111111", "222222"} {
		if _, hit := auth.MatchTOTPStep(secret, wrong, time.Now()); hit {
			wrong = c
		}
	}
	for i := 0; i < secondFactorFree; i++ {
		if c := login(wrong, nil); c != 401 {
			t.Fatalf("wrong code %d: %d", i, c)
		}
	}
	e.waitPush("Wrong two-factor codes")
	var audits int
	if e.scan(&audits, `SELECT count(*) FROM audit_log WHERE user_id = $1 AND action = 'auth.second_factor_guessing'`, e.ids["A"]); audits != 1 {
		t.Errorf("%d audit entries, want 1", audits)
	}

	// From now on every code waits, wherever it comes from.
	begin := time.Now()
	for i := 0; i < 2; i++ {
		if c := login(wrong, nil); c != 401 {
			t.Fatalf("slowed wrong code: %d", c)
		}
	}
	if d := time.Since(begin); d < 2*secondFactorDelay {
		t.Fatalf("two codes were checked within %v", d)
	}

	// The owner is never kept out: a phone that was signed in before is not slowed,
	// a recovery code is not either, and elsewhere the code works after the pause.
	secondFactorDelay = time.Hour
	if c := login(wrong, map[string]string{"X-Install-Id": install}); c != 401 {
		t.Fatalf("known phone, wrong code: %d", c)
	}
	const recovery = "ABCDEFGHJK"
	e.exec(`INSERT INTO totp_recovery_codes (user_id, code_hash) VALUES ($1, $2)`, e.ids["A"], auth.MACCode(e.srv.recoveryKey(), recovery))
	if c := login(recovery, nil); c != 200 {
		t.Fatalf("recovery code: %d", c)
	}
	secondFactorDelay = 300 * time.Millisecond
	if c := login(mustCode(t, secret, time.Now()), nil); c != 200 {
		t.Fatalf("right code from a new place: %d", c)
	}
}

// The queue is short, lets one code through at a time and is dropped when empty.
func TestSecondFactorQueue(t *testing.T) {
	old := secondFactorDelay
	secondFactorDelay = 200 * time.Millisecond
	defer func() { secondFactorDelay = old }()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	const n = 10
	results := make(chan bool, n)
	begin := time.Now()
	for i := 0; i < n; i++ {
		go func() { results <- waitSlowLane(ctx, "queue-test") }()
	}
	passed := 0
	for i := 0; i < n; i++ {
		if <-results {
			passed++
		}
	}
	if passed != secondFactorQueue {
		t.Errorf("%d let through, want %d", passed, secondFactorQueue)
	}
	if d := time.Since(begin); d < secondFactorQueue*secondFactorDelay {
		t.Errorf("%d let through within %v", passed, d)
	}
	if !waitSlowLane(ctx, "queue-test") {
		t.Error("an empty queue must accept again")
	}
	cancel()
	if waitSlowLane(ctx, "queue-test") {
		t.Error("a client that has gone must not be let through")
	}
	slowLanesMu.Lock()
	defer slowLanesMu.Unlock()
	if slowLanes["queue-test"] != nil {
		t.Error("an empty queue must not be kept")
	}
}

// ---- registration ---------------------------------------------------------------

func TestRegistrationAnswerHasDatabasePrecision(t *testing.T) {
	for i := 0; i < 50; i++ {
		u := decoyRegistration("a@b.c", "A", nil, models.RoleMember)
		if u.CreatedAt.Nanosecond()%1000 != 0 || !u.CreatedAt.Equal(u.UpdatedAt) {
			t.Fatalf("created %v updated %v", u.CreatedAt, u.UpdatedAt)
		}
	}
}

// ---- refresh token reuse ----------------------------------------------------------

func TestReusedRefreshTokenStopsAccessButDoesNotLockThePhone(t *testing.T) {
	f := newLockFixture(t)
	ctx := context.Background()
	p := f.phone("install-reuse-1")
	other := f.phone("install-reuse-2")
	first := *p
	if code, _ := f.doRefresh(p); code != 200 {
		t.Fatalf("refresh: %d", code)
	}
	// A lost answer: the same token again is fine and ends nothing.
	retry := first
	if code, _ := f.doRefresh(&retry); code != 200 {
		t.Fatalf("retry after a lost answer: %d", code)
	}
	if code, _ := f.call("GET", "/auth/sessions", p, true, nil); code != 200 {
		t.Fatalf("after a retry the sign-in must go on: %d", code)
	}
	if code, _ := f.doRefresh(p); code != 200 {
		t.Fatalf("second refresh: %d", code)
	}
	replay := first
	code, out := f.doRefresh(&replay)
	if code != 401 || out["code"] != nil {
		t.Fatalf("replay: %d %v (must not tell the app to forget the password)", code, out)
	}
	for name, access := range map[string]string{"first": first.access, "latest": p.access} {
		q := *p
		q.access = access
		if code, _ := f.call("GET", "/auth/sessions", &q, true, nil); code != http.StatusUnauthorized {
			t.Errorf("%s access token after reuse: %d", name, code)
		}
	}
	// The owner's phone goes on reporting, is not locked, and signs in by itself.
	f.wantReport(p, 204)
	var locks int
	if err := f.pool.QueryRow(ctx, `SELECT count(*) FROM sign_in_locks WHERE user_id = $1`, f.c).Scan(&locks); err != nil || locks != 0 {
		t.Fatalf("locks: %d %v", locks, err)
	}
	if code, out := f.login(p, signInSilent); code != 200 {
		t.Fatalf("automatic sign-in afterwards: %d %v", code, out)
	}
	if code, _ := f.call("GET", "/auth/sessions", p, true, nil); code != 200 {
		t.Fatalf("new sign-in: %d", code)
	}
	// The old token turning up once more leaves the new sign-in alone.
	replay = first
	f.doRefresh(&replay)
	if code, _ := f.call("GET", "/auth/sessions", p, true, nil); code != 200 {
		t.Fatalf("new sign-in after a late replay: %d", code)
	}
	if code, _ := f.call("GET", "/auth/sessions", other, true, nil); code != 200 {
		t.Fatalf("the other phone: %d", code)
	}
}
