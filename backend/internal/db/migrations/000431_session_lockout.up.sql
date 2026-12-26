-- Signing a phone out for good, and keeping a reporting phone signed in.
--
-- refresh_sessions.ended_by: set when a PERSON ended the sign-in ('user',
--   'admin', 'logout_all', 'logout'); NULL for automatic endings (idle, replaced
--   by a newer sign-in, over the cap, token reuse, password change).
-- devices.ingest_key_suspended_at: the phone's reporting key is refused while
--   set. The key itself stays, so a phone whose owner types the password again
--   carries on reporting without having to obtain a new key.
-- sign_in_locks: app installs that must not sign in again with a saved
--   password. refused_at is when an older app (which does not say whether the
--   password was typed) had its one automatic attempt refused.
ALTER TABLE refresh_sessions ADD COLUMN IF NOT EXISTS ended_by text;
ALTER TABLE devices ADD COLUMN IF NOT EXISTS ingest_key_suspended_at timestamptz;
CREATE TABLE IF NOT EXISTS sign_in_locks (
    user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    install_id text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    refused_at timestamptz,
    PRIMARY KEY (user_id, install_id)
);

-- Phones registered before devices.install_id existed carry ''. Where there is
-- exactly one such reporting phone and exactly one live app sign-in without a
-- device, they belong together. Everything else is linked by the app's next
-- request.
WITH dev AS (
    SELECT user_id, min(id::text) AS id FROM devices
    WHERE install_id = '' AND ingest_key_hash IS NOT NULL AND platform <> 'web'
    GROUP BY user_id HAVING count(*) = 1
), ses AS (
    SELECT rs.user_id, min(rs.client_key) AS client_key FROM refresh_sessions rs
    WHERE rs.client_key IS NOT NULL AND rs.used_at IS NULL AND rs.revoked_at IS NULL AND rs.expires_at > now()
      AND NOT EXISTS (SELECT 1 FROM devices x WHERE x.user_id = rs.user_id AND x.install_id = rs.client_key)
    GROUP BY rs.user_id HAVING count(DISTINCT rs.client_key) = 1
)
UPDATE devices d SET install_id = ses.client_key
FROM dev JOIN ses ON ses.user_id = dev.user_id
WHERE d.id::text = dev.id;
