DROP INDEX IF EXISTS idx_refresh_sessions_ended;
DROP TABLE IF EXISTS sign_in_locks;
-- A suspended key must not come back to life when the column goes.
UPDATE devices SET ingest_key_hash = NULL, ingest_key_expires_at = NULL WHERE ingest_key_suspended_at IS NOT NULL;
ALTER TABLE devices DROP COLUMN IF EXISTS ingest_key_suspended_at;
ALTER TABLE refresh_sessions DROP COLUMN IF EXISTS ended_by;
