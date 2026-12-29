DROP INDEX IF EXISTS idx_refresh_sessions_reused;
ALTER TABLE refresh_sessions DROP COLUMN IF EXISTS reused_at;
DROP TRIGGER IF EXISTS trg_reset_codes_end_with_credentials ON users;
DROP FUNCTION IF EXISTS reset_codes_end_with_credentials();
DROP TRIGGER IF EXISTS trg_invites_follow_circle_admin ON circle_members;
DROP FUNCTION IF EXISTS invites_follow_circle_admin();
DROP TRIGGER IF EXISTS trg_users_managed_by_family ON users;
DROP FUNCTION IF EXISTS users_managed_by_family_clear();
ALTER TABLE users DROP COLUMN IF EXISTS managed_by_family_id;
