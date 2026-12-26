-- Signing a phone out for good, and keeping a reporting phone signed in.
--
-- refresh_sessions.ended_by: set when a PERSON ended the sign-in ('user',
--   'admin', 'logout_all', 'logout'); NULL for automatic endings (idle, replaced
--   by a newer sign-in, over the cap, token reuse, password change).
--   'user', 'admin' and 'logout_all' become 'password' once the password is
--   changed: the sign-in stays ended, but its phone is not locked any more.
-- devices.ingest_key_suspended_at: the phone's reporting key is refused while
--   set, and no push is sent to it. The key itself stays, so a phone whose owner
--   types the password again carries on reporting without having to obtain a new
--   key.
-- sign_in_locks: app installs that must not sign in again with a saved
--   password.
ALTER TABLE refresh_sessions ADD COLUMN IF NOT EXISTS ended_by text;
ALTER TABLE devices ADD COLUMN IF NOT EXISTS ingest_key_suspended_at timestamptz;
CREATE TABLE IF NOT EXISTS sign_in_locks (
    user_id    uuid NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    install_id text NOT NULL,
    created_at timestamptz NOT NULL DEFAULT now(),
    PRIMARY KEY (user_id, install_id)
);

-- Phones registered before devices.install_id existed carry '' and stay that way
-- until the app's next request links them: guessing here which sign-in belongs to
-- which phone could stop or take over the wrong one.

-- Every signed-in request asks whether its sign-in was ended by a person. A
-- healthy sign-in has no such row, so without this the whole family is read.
CREATE INDEX IF NOT EXISTS idx_refresh_sessions_ended
    ON refresh_sessions (family_id) WHERE ended_by IS NOT NULL;
