package handlers

import (
	"context"
	"crypto/rand"
	"encoding/json"
	"errors"
	"fmt"
	"math/big"
	"net/http"
	"strings"
	"time"

	"github.com/jackc/pgx/v5"
	"github.com/TheTractorHacker/openfamily/backend/internal/middleware"
	"github.com/TheTractorHacker/openfamily/backend/internal/models"
)

// inviteError is a user-facing invite-code validation failure (invalid,
// expired, or exhausted). It is distinct from internal errors so the handler
// can map it to a 400 rather than a 500.
type inviteError struct{ msg string }

func (e *inviteError) Error() string { return e.msg }

// inviteCodeAlphabet is a Crockford-style base32 alphabet: digits and letters
// with the ambiguous characters (0/O, 1/I/L) removed, so codes are easy to read
// and type. 8 characters give ~40 bits of entropy.
const (
	inviteCodeAlphabet = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"
	inviteCodeLength   = 8
)

// generateInviteCode returns a cryptographically random 8-character code drawn
// from inviteCodeAlphabet.
func generateInviteCode() (string, error) {
	b := make([]byte, inviteCodeLength)
	for i := range b {
		n, err := rand.Int(rand.Reader, big.NewInt(int64(len(inviteCodeAlphabet))))
		if err != nil {
			return "", err
		}
		b[i] = inviteCodeAlphabet[n.Int64()]
	}
	return string(b), nil
}

// normalizeCode uppercases a code and strips everything but letters and digits,
// so "ab12-cd34" and "AB12CD34" match the same stored code.
func normalizeCode(code string) string {
	var b strings.Builder
	for _, r := range strings.ToUpper(strings.TrimSpace(code)) {
		if (r >= 'A' && r <= 'Z') || (r >= '0' && r <= '9') {
			b.WriteRune(r)
		}
	}
	return b.String()
}

// consumeInviteCode validates and consumes an invite code within tx, returning
// the family id and role the joining user should be assigned. It locks the code
// row (FOR UPDATE) so concurrent registrations cannot both consume the same
// single-use code. A user-facing failure returns an *inviteError; a real
// database failure returns the underlying error.
func (s *Server) consumeInviteCode(ctx context.Context, tx pgx.Tx, code string) (string, models.Role, error) {
	familyID, _, role, err := s.redeemInviteCode(ctx, tx, code, false)
	if err != nil {
		return "", "", err
	}
	return *familyID, role, nil
}

// redeemInviteCode validates and consumes a code. With circleOK false a code for a circle that is not a legacy family is
// refused (only POST /circles/join can redeem it for an existing account). With circleOK true, sign-up accepts it too and
// the caller adds the new account to the returned circle; familyID is then nil.
func (s *Server) redeemInviteCode(ctx context.Context, tx pgx.Tx, code string, circleOK bool) (familyID *string, circleID string, role models.Role, err error) {
	code = normalizeCode(code)
	if code == "" {
		return nil, "", "", &inviteError{msg: "invalid invite code"}
	}
	var (
		id        string
		maxUses   int
		uses      int
		expiresAt *time.Time
	)
	err = tx.QueryRow(ctx, `
		SELECT id, family_id, COALESCE(circle_id, family_id)::text, role, max_uses, uses, expires_at
		FROM invite_codes ic WHERE code = $1
		  AND EXISTS (SELECT 1 FROM circles c WHERE c.id = COALESCE(ic.circle_id, ic.family_id) AND `+circleLiveSQL+`)
		  AND `+inviteCreatorOKSQL+`
		FOR UPDATE`, code,
	).Scan(&id, &familyID, &circleID, &role, &maxUses, &uses, &expiresAt)
	if errors.Is(err, pgx.ErrNoRows) {
		return nil, "", "", &inviteError{msg: "invalid invite code"}
	}
	if err != nil {
		return nil, "", "", err
	}
	if expiresAt != nil && time.Now().After(*expiresAt) {
		return nil, "", "", &inviteError{msg: inviteGenericMsg}
	}
	if uses >= maxUses {
		return nil, "", "", &inviteError{msg: inviteGenericMsg}
	}
	if familyID == nil && !circleOK {
		// A code for a circle that is not a legacy family: only
		// POST /circles/join can redeem it. Rejected before it is consumed.
		return nil, "", "", &inviteError{msg: "invalid invite code"}
	}
	if _, err := tx.Exec(ctx, `UPDATE invite_codes SET uses = uses + 1 WHERE id = $1`, id); err != nil {
		return nil, "", "", err
	}
	return familyID, circleID, role, nil
}

// inviteCreatorOKSQL is true for an invite (alias ic) whose creator could still
// make it: an admin of its circle, or a platform administrator.
const inviteCreatorOKSQL = `EXISTS (SELECT 1 FROM users iu WHERE iu.id = ic.created_by AND (iu.platform_admin
	OR EXISTS (SELECT 1 FROM circle_members im WHERE im.user_id = iu.id AND im.role = 'admin'
	           AND im.circle_id = COALESCE(ic.circle_id, ic.family_id))))`

// lockInviteRights makes a redemption wait for a removal or demotion of the
// invite's creator that is under way, and the other way round, so that
// inviteCreatorOKSQL is true or false for the whole transaction. Call it first in
// the transaction: family, circle, then membership is the order in which
// membership changes lock. The circle lock lets one redemption through at a time:
// adding a member locks the circle anyway (e2ee_member_lanes_guard), and a shared
// lock here would make people who join at the same moment block each other.
func lockInviteRights(ctx context.Context, tx pgx.Tx, code string) error {
	for _, q := range []string{
		`SELECT 1 FROM families WHERE id = (SELECT COALESCE(circle_id, family_id) FROM invite_codes WHERE code = $1) FOR KEY SHARE`,
		`SELECT 1 FROM circles WHERE id = (SELECT COALESCE(circle_id, family_id) FROM invite_codes WHERE code = $1) FOR NO KEY UPDATE`,
		`SELECT 1 FROM circle_members WHERE (circle_id, user_id) = (SELECT COALESCE(circle_id, family_id), created_by FROM invite_codes WHERE code = $1) FOR SHARE`,
	} {
		if _, err := tx.Exec(ctx, q, code); err != nil {
			return err
		}
	}
	return nil
}

// insertInviteCode generates a unique code and inserts it within tx, returning
// the created row. It retries on the (astronomically unlikely) code collision.
func (s *Server) insertInviteCode(ctx context.Context, tx pgx.Tx, familyID string, createdBy *string, role models.Role, maxUses int, expiresAt *time.Time) (models.InviteCode, error) {
	var ic models.InviteCode
	for attempt := 0; attempt < 5; attempt++ {
		code, err := generateInviteCode()
		if err != nil {
			return ic, err
		}
		err = tx.QueryRow(ctx, `
			INSERT INTO invite_codes (code, family_id, created_by, role, max_uses, expires_at)
			VALUES ($1, $2, $3, $4, $5, $6)
			RETURNING id, code, family_id, created_by, role, max_uses, uses, expires_at, created_at`,
			code, familyID, createdBy, role, maxUses, expiresAt,
		).Scan(&ic.ID, &ic.Code, &ic.FamilyID, &ic.CreatedBy, &ic.Role, &ic.MaxUses, &ic.Uses, &ic.ExpiresAt, &ic.CreatedAt)
		if err == nil {
			return ic, nil
		}
		if isUniqueViolation(err) {
			continue
		}
		return ic, err
	}
	return ic, errors.New("failed to generate a unique invite code")
}

const (
	maxInviteUses       = 50
	maxInviteExpiryHrs  = 30 * 24
	defaultInviteExpiry = 7 * 24
)

// normalizeInviteParams applies defaults to an invite request: role defaults to
// member, max_uses to 1, and expiry to 7 days when not specified. Values above
// maxInviteUses / 30 days are rejected (BSEC-019), which also rules out
// time.Duration overflow from absurd expires_in_hours.
func normalizeInviteParams(role models.Role, maxUses, expiresInHours int) (models.Role, int, *time.Time, error) {
	if role == "" {
		role = models.RoleMember
	}
	if !role.Valid() {
		return "", 0, nil, errors.New("invalid role")
	}
	if maxUses <= 0 {
		maxUses = 1
	}
	if maxUses > maxInviteUses {
		return "", 0, nil, fmt.Errorf("max_uses must be at most %d", maxInviteUses)
	}
	hours := expiresInHours
	if hours <= 0 {
		hours = defaultInviteExpiry
	}
	if hours > maxInviteExpiryHrs {
		return "", 0, nil, fmt.Errorf("expires_in_hours must be at most %d", maxInviteExpiryHrs)
	}
	t := time.Now().Add(time.Duration(hours) * time.Hour)
	return role, maxUses, &t, nil
}

// CreateFamilyInvite generates an invite code for the caller's family (family
// admin only). The code assigns the joining user to this family with the given
// role.
func (s *Server) CreateFamilyInvite(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	familyID, err := s.familyIDForUser(r.Context(), claims.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load family")
		return
	}
	if familyID == "" {
		writeError(w, http.StatusNotFound, "no family")
		return
	}
	isAdmin, err := s.userIsAdmin(r.Context(), claims.UserID)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load role")
		return
	}
	if !isAdmin {
		writeError(w, http.StatusForbidden, "admin only")
		return
	}

	var req struct {
		Role           models.Role `json:"role"`
		MaxUses        int         `json:"max_uses"`
		ExpiresInHours int         `json:"expires_in_hours"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	role, maxUses, expiresAt, err := normalizeInviteParams(req.Role, req.MaxUses, req.ExpiresInHours)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}

	tx, err := s.Pool.Begin(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to begin transaction")
		return
	}
	defer tx.Rollback(r.Context())

	ic, err := s.insertInviteCode(r.Context(), tx, familyID, &claims.UserID, role, maxUses, expiresAt)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create invite code")
		return
	}
	if err := tx.Commit(r.Context()); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to commit")
		return
	}

	s.logAudit(r.Context(), claims.UserID, familyID, "family.invite_created",
		"created invite code "+inviteCodeTail(ic.Code), clientIP(r))
	writeJSON(w, http.StatusCreated, ic)
}

// JoinFamily assigns an already-registered user to a family by consuming an
// invite code. This covers users who registered before invites were required
// (or in open mode) and now want to join a family. A user who already belongs
// to a family is rejected so joining cannot silently abandon it.
func (s *Server) JoinFamily(w http.ResponseWriter, r *http.Request) {
	if !s.allowAuth(w, authIPKey("join", clientIP(r)), joinPerIP, joinWindow) {
		return
	}
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	var req struct {
		Code string `json:"code"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	code := strings.TrimSpace(req.Code)
	if code == "" {
		writeError(w, http.StatusBadRequest, "code is required")
		return
	}
	if s.inviteLocked(w, r, normalizeCode(code), claims.UserID) {
		return
	}

	tx, err := s.Pool.Begin(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to begin transaction")
		return
	}
	defer tx.Rollback(r.Context())

	if err := lockInviteRights(r.Context(), tx, normalizeCode(code)); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to validate invite code")
		return
	}
	var existingFamily *string
	if err := tx.QueryRow(r.Context(), `SELECT family_id FROM users WHERE id = $1 FOR UPDATE`, claims.UserID).Scan(&existingFamily); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to load user")
		return
	}
	if existingFamily != nil {
		writeError(w, http.StatusConflict, "user already belongs to a family")
		return
	}

	familyID, role, err := s.consumeInviteCode(r.Context(), tx, code)
	if err == nil && oldAppBlocksJoin(r.Context(), tx, familyID, claims.UserID) {
		writeUpdateRequired(w, nil)
		return
	}
	if err != nil {
		var ie *inviteError
		if errors.As(err, &ie) {
			s.inviteFailed(normalizeCode(code), claims.UserID)
			writeError(w, http.StatusBadRequest, ie.msg)
		} else {
			writeError(w, http.StatusInternalServerError, "failed to validate invite code")
		}
		return
	}

	if _, err := tx.Exec(r.Context(), `
		UPDATE users SET family_id = $1, role = $2, updated_at = now()
		WHERE id = $3`, familyID, role, claims.UserID); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to join family")
		return
	}
	if err := tx.Commit(r.Context()); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to commit")
		return
	}

	s.logAudit(r.Context(), claims.UserID, familyID, "family.join",
		"joined family via invite code", clientIP(r))
	writeJSON(w, http.StatusOK, map[string]string{"status": "ok"})
}

// adminInvite is an invite code tagged with its family name, for the admin
// panel list.
type adminInvite struct {
	models.InviteCode
	FamilyName string `json:"family_name"`
	// CircleID/CircleName are set for invites that join a circle (family-backed
	// circles share the family id).
	CircleID   *string `json:"circle_id"`
	CircleName *string `json:"circle_name"`
}

// AdminCreateInvite generates an invite code for any family (platform admin).
func (s *Server) AdminCreateInvite(w http.ResponseWriter, r *http.Request) {
	claims := middleware.ClaimsFromContext(r.Context())
	if claims == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	var req struct {
		FamilyID       string      `json:"family_id"`
		Role           models.Role `json:"role"`
		MaxUses        int         `json:"max_uses"`
		ExpiresInHours int         `json:"expires_in_hours"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		writeError(w, http.StatusBadRequest, "invalid request body")
		return
	}
	if req.FamilyID == "" {
		writeError(w, http.StatusBadRequest, "family_id is required")
		return
	}
	role, maxUses, expiresAt, err := normalizeInviteParams(req.Role, req.MaxUses, req.ExpiresInHours)
	if err != nil {
		writeError(w, http.StatusBadRequest, err.Error())
		return
	}

	// Verify the family exists before inserting (FK would also catch this, but
	// a clear 404 is friendlier than a 500).
	var exists bool
	if !knownIDShape(w, req.FamilyID, "family") {
		return
	}
	if err := s.Pool.QueryRow(r.Context(), `SELECT EXISTS(SELECT 1 FROM families WHERE id = $1)`, req.FamilyID).Scan(&exists); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to verify family")
		return
	}
	if !exists {
		writeError(w, http.StatusNotFound, "family not found")
		return
	}

	tx, err := s.Pool.Begin(r.Context())
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to begin transaction")
		return
	}
	defer tx.Rollback(r.Context())

	ic, err := s.insertInviteCode(r.Context(), tx, req.FamilyID, &claims.UserID, role, maxUses, expiresAt)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to create invite code")
		return
	}
	if err := tx.Commit(r.Context()); err != nil {
		writeError(w, http.StatusInternalServerError, "failed to commit")
		return
	}

	s.logAudit(r.Context(), claims.UserID, req.FamilyID, "admin.invite_created",
		"created invite code "+inviteCodeTail(ic.Code)+" for family "+req.FamilyID, clientIP(r))
	writeJSON(w, http.StatusCreated, ic)
}

// AdminListInvites returns every invite code across all families, tagged with
// the family name (platform admin).
func (s *Server) AdminListInvites(w http.ResponseWriter, r *http.Request) {
	if middleware.ClaimsFromContext(r.Context()) == nil {
		writeError(w, http.StatusUnauthorized, "unauthenticated")
		return
	}
	rows, err := s.Pool.Query(r.Context(), `
		SELECT ic.id, ic.code, COALESCE(ic.family_id, ic.circle_id), ic.created_by, ic.role, ic.max_uses,
		       ic.uses, ic.expires_at, ic.created_at, COALESCE(f.name, ''),
		       ic.circle_id, c.name
		FROM invite_codes ic
		LEFT JOIN families f ON f.id = ic.family_id
		LEFT JOIN circles c ON c.id = ic.circle_id
		ORDER BY ic.created_at DESC`)
	if err != nil {
		writeError(w, http.StatusInternalServerError, "failed to list invite codes")
		return
	}
	defer rows.Close()

	invites := []adminInvite{}
	for rows.Next() {
		var inv adminInvite
		if err := rows.Scan(&inv.ID, &inv.Code, &inv.FamilyID, &inv.CreatedBy, &inv.Role,
			&inv.MaxUses, &inv.Uses, &inv.ExpiresAt, &inv.CreatedAt, &inv.FamilyName,
			&inv.CircleID, &inv.CircleName); err != nil {
			writeError(w, http.StatusInternalServerError, "failed to scan invite code")
			return
		}
		invites = append(invites, inv)
	}
	if rows.Err() != nil {
		writeError(w, http.StatusInternalServerError, "failed to read invite codes")
		return
	}
	writeJSON(w, http.StatusOK, invites)
}

// inviteCodeTail returns a masked form of an invite code for audit details:
// the code is a bearer credential and must not be stored in clear text.
func inviteCodeTail(code string) string {
	if len(code) <= 4 {
		return "****"
	}
	return "..." + code[len(code)-4:]
}
