-- Rules about who may act on an account, kept in the database so that every
-- write path follows them in its own transaction. Idempotent.

-- 1. Accounts a family manages -----------------------------------------------
--
-- users.managed_by_family_id: the family this account was created in as a child
-- account (sign-up with a child invite, or an administrator creating it there).
-- Only such an account may get a password reset code from an admin of that
-- family. It is set when the account is created and never afterwards. It is
-- cleared for good when the person leaves the family or stops being a child, so
-- making somebody a child (again) does not bring the right back.
ALTER TABLE users ADD COLUMN IF NOT EXISTS managed_by_family_id UUID REFERENCES families(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION users_managed_by_family_clear() RETURNS trigger AS $$
BEGIN
    IF NEW.managed_by_family_id IS NOT NULL
       AND (NEW.role <> 'child' OR NEW.family_id IS DISTINCT FROM NEW.managed_by_family_id) THEN
        NEW.managed_by_family_id := NULL;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_users_managed_by_family ON users;
CREATE TRIGGER trg_users_managed_by_family BEFORE INSERT OR UPDATE OF family_id, role, managed_by_family_id ON users
    FOR EACH ROW EXECUTE FUNCTION users_managed_by_family_clear();

-- Existing accounts count only when it is certain: a child whose membership of
-- the family is as old as the account itself (same transaction), whose creation
-- is in the audit log, and whose role was never changed since. For everybody else
-- the server administrator issues the code.
UPDATE users u SET managed_by_family_id = u.family_id
WHERE u.role = 'child' AND u.family_id IS NOT NULL AND u.managed_by_family_id IS NULL
  AND EXISTS (SELECT 1 FROM circle_members cm
              WHERE cm.circle_id = u.family_id AND cm.user_id = u.id AND cm.joined_at = u.created_at)
  AND EXISTS (SELECT 1 FROM audit_log a
              WHERE (a.action = 'auth.register' AND a.user_id = u.id)
                 OR (a.action = 'admin.user_created' AND a.detail LIKE 'created user ' || u.id::text || ' %'))
  AND NOT EXISTS (SELECT 1 FROM audit_log a
              WHERE a.action IN ('family.role_change', 'circle.role_change', 'admin.user_role_updated', 'admin.member_moved')
                AND a.detail LIKE '%' || u.id::text || '%');

-- 2. Invites end with the rights of the person who made them -----------------
--
-- When somebody stops being an admin of a circle (removed, left, demoted, moved),
-- the open invites they made for it are withdrawn. Platform administrators may
-- invite into any circle, so theirs stay. Redemption checks the same rule.
CREATE OR REPLACE FUNCTION invites_follow_circle_admin() RETURNS trigger AS $$
BEGIN
    IF OLD.role = 'admin' AND (TG_OP = 'DELETE' OR NEW.role <> 'admin') THEN
        DELETE FROM invite_codes ic
        WHERE ic.created_by = OLD.user_id AND COALESCE(ic.circle_id, ic.family_id) = OLD.circle_id
          AND ic.uses < ic.max_uses
          AND NOT EXISTS (SELECT 1 FROM users u WHERE u.id = OLD.user_id AND u.platform_admin);
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_invites_follow_circle_admin ON circle_members;
CREATE TRIGGER trg_invites_follow_circle_admin AFTER DELETE OR UPDATE OF role ON circle_members
    FOR EACH ROW EXECUTE FUNCTION invites_follow_circle_admin();

-- 3. A reset code ends with the password (or email) it was issued for --------
CREATE OR REPLACE FUNCTION reset_codes_end_with_credentials() RETURNS trigger AS $$
BEGIN
    DELETE FROM password_reset_codes WHERE user_id = NEW.id AND used_at IS NULL;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_reset_codes_end_with_credentials ON users;
CREATE TRIGGER trg_reset_codes_end_with_credentials AFTER UPDATE OF password_hash, email ON users
    FOR EACH ROW WHEN (OLD.password_hash IS DISTINCT FROM NEW.password_hash OR OLD.email IS DISTINCT FROM NEW.email)
    EXECUTE FUNCTION reset_codes_end_with_credentials();

-- 4. Sign-ins ended because a spent refresh token was presented again --------
--
-- Kept apart from ended_by, which means that a PERSON ended the sign-in and locks
-- its phone. Here only the access tokens of the sign-in stop: the phone keeps
-- reporting and may sign in again by itself.
ALTER TABLE refresh_sessions ADD COLUMN IF NOT EXISTS reused_at timestamptz;
CREATE INDEX IF NOT EXISTS idx_refresh_sessions_reused
    ON refresh_sessions (family_id) WHERE reused_at IS NOT NULL;
