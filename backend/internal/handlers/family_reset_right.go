package handlers

import (
	"context"
	"errors"

	"github.com/jackc/pgx/v5"
)

// familyResetRight says whether an admin of a family may issue a password reset
// code for target. A code hands over the whole account, so it takes more than
// being in the same family: the account must have been created in that family as a
// child account and have been one ever since (users.managed_by_family_id, kept by
// the triggers of migration 000433), and must not belong to any other circle.
// Everybody else, other admins above all, goes to the server administrator.
// visible is false when target is nobody the actor may know about here.
func familyResetRight(ctx context.Context, q rowQuerier, actorID, targetID string) (visible, allowed bool, err error) {
	err = q.QueryRow(ctx, `
		SELECT COALESCE(a.role = 'admin' AND t.family_id = a.family_id AND NOT t.platform_admin, false),
		       COALESCE(a.role = 'admin' AND t.family_id = a.family_id AND NOT t.platform_admin
		         AND t.role = 'child' AND t.managed_by_family_id = a.family_id
		         AND NOT EXISTS (SELECT 1 FROM circle_members cm
		                         WHERE cm.user_id = t.id AND (cm.circle_id <> a.family_id OR cm.role = 'admin')), false)
		FROM users a, users t WHERE a.id = $1 AND t.id = $2 AND a.id <> t.id`, actorID, targetID).Scan(&visible, &allowed)
	return visible, allowed, err
}

// resetIssuerStillAllowed checks at redemption that whoever issued a code could
// still issue it now: the family may have changed since.
func resetIssuerStillAllowed(ctx context.Context, q rowQuerier, issuerID *string, targetID string) (bool, error) {
	if issuerID == nil {
		return false, nil // the issuer's account is gone
	}
	var platformAdmin bool
	if err := q.QueryRow(ctx, `SELECT platform_admin FROM users WHERE id = $1`, *issuerID).Scan(&platformAdmin); err != nil {
		return false, err
	}
	if platformAdmin {
		return true, nil
	}
	_, allowed, err := familyResetRight(ctx, q, *issuerID, targetID)
	if errors.Is(err, pgx.ErrNoRows) {
		return false, nil
	}
	return allowed, err
}
