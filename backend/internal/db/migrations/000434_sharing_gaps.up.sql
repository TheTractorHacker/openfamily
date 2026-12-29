-- 000434_sharing_gaps.up.sql
-- When a person was NOT sharing their location, so that history, trips and
-- driving data recorded in those times stay theirs after sharing resumes.
--
--   circle_id NULL  a pause of all sharing (sharing_pauses). ended_at is known
--                   from the start (paused_until), so a pause that runs out by
--                   itself needs no job; resuming early moves it to now().
--   circle_id set   sharing switched off in that one circle. ended_at NULL
--                   while it is still off.
--
-- Triggers write the rows, so every code path that pauses or switches sharing
-- is covered. Intervals from before this migration were never stored and cannot
-- be rebuilt, with two exceptions taken from what is in force right now: a
-- running pause counts from its start, and sharing that is off now counts from
-- the join (when it was switched off is unknown, so nothing older reappears).
-- Idempotent.
CREATE TABLE IF NOT EXISTS sharing_gaps (
    id         BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    user_id    UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    circle_id  UUID REFERENCES circles(id) ON DELETE CASCADE,
    started_at TIMESTAMPTZ NOT NULL,
    ended_at   TIMESTAMPTZ,
    CHECK (ended_at IS NULL OR ended_at >= started_at),
    CHECK (circle_id IS NOT NULL OR ended_at IS NOT NULL)
);
CREATE INDEX IF NOT EXISTS idx_sharing_gaps_user ON sharing_gaps (user_id, circle_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_sharing_gaps_open ON sharing_gaps (user_id, circle_id) WHERE ended_at IS NULL;

CREATE OR REPLACE FUNCTION sharing_gaps_from_pause() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        UPDATE sharing_gaps SET ended_at = GREATEST(started_at, now())
        WHERE user_id = OLD.user_id AND circle_id IS NULL AND ended_at > now();
        RETURN OLD;
    END IF;
    -- A pause that is still running is changed, never doubled.
    UPDATE sharing_gaps SET ended_at = GREATEST(started_at, now(), NEW.paused_until)
    WHERE user_id = NEW.user_id AND circle_id IS NULL AND ended_at > now();
    IF NOT FOUND AND NEW.paused_until > now() THEN
        INSERT INTO sharing_gaps (user_id, started_at, ended_at) VALUES (NEW.user_id, now(), NEW.paused_until);
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_sharing_gaps_pause ON sharing_pauses;
CREATE TRIGGER trg_sharing_gaps_pause AFTER INSERT OR UPDATE OR DELETE ON sharing_pauses
    FOR EACH ROW EXECUTE FUNCTION sharing_gaps_from_pause();

CREATE OR REPLACE FUNCTION sharing_gaps_from_member() RETURNS trigger AS $$
BEGIN
    IF TG_OP = 'DELETE' THEN
        -- Someone who comes back is read from the new join time on.
        DELETE FROM sharing_gaps WHERE user_id = OLD.user_id AND circle_id = OLD.circle_id;
        RETURN OLD;
    END IF;
    IF NEW.sharing_enabled THEN
        UPDATE sharing_gaps SET ended_at = GREATEST(started_at, now())
        WHERE user_id = NEW.user_id AND circle_id = NEW.circle_id AND ended_at IS NULL;
    ELSE
        INSERT INTO sharing_gaps (user_id, circle_id, started_at) VALUES (NEW.user_id, NEW.circle_id, now())
        ON CONFLICT (user_id, circle_id) WHERE ended_at IS NULL DO NOTHING;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_sharing_gaps_member ON circle_members;
CREATE TRIGGER trg_sharing_gaps_member AFTER INSERT OR UPDATE OF sharing_enabled OR DELETE ON circle_members
    FOR EACH ROW EXECUTE FUNCTION sharing_gaps_from_member();

INSERT INTO sharing_gaps (user_id, started_at, ended_at)
SELECT p.user_id, LEAST(p.created_at, now()), p.paused_until FROM sharing_pauses p
WHERE p.paused_until > now()
  AND NOT EXISTS (SELECT 1 FROM sharing_gaps g WHERE g.user_id = p.user_id AND g.circle_id IS NULL AND g.ended_at > now());

INSERT INTO sharing_gaps (user_id, circle_id, started_at)
SELECT m.user_id, m.circle_id, LEAST(m.joined_at, now()) FROM circle_members m
WHERE NOT m.sharing_enabled
ON CONFLICT (user_id, circle_id) WHERE ended_at IS NULL DO NOTHING;

-- All times except the person's pauses: what anybody else may read at most.
CREATE OR REPLACE FUNCTION location_unpaused_times(p_subject UUID) RETURNS tstzmultirange
LANGUAGE sql STABLE AS $$
    SELECT '{(,)}'::tstzmultirange - COALESCE(
        (SELECT range_agg(tstzrange(g.started_at, g.ended_at)) FROM sharing_gaps g
          WHERE g.user_id = p_subject AND g.circle_id IS NULL), '{}'::tstzmultirange)
$$;

-- The times of p_subject's location data that p_viewer may read through
-- p_circles: per circle from the later of the two join times on, without the
-- times the subject had sharing off there; then all circles together, without
-- the subject's pauses. A circle counts only while both are live members and
-- the subject shares in it. One's own data has no limit.
CREATE OR REPLACE FUNCTION location_visible_times(p_viewer UUID, p_subject UUID, p_circles UUID[]) RETURNS tstzmultirange
LANGUAGE sql STABLE AS $$
    SELECT CASE WHEN p_viewer = p_subject THEN '{(,)}'::tstzmultirange
    ELSE COALESCE((
        SELECT range_agg(r.span)
        FROM live_circle_members v
        JOIN live_circle_members s ON s.circle_id = v.circle_id AND s.user_id = p_subject AND s.sharing_enabled
        CROSS JOIN LATERAL unnest(
            tstzmultirange(tstzrange(GREATEST(v.joined_at, s.joined_at), NULL)) - COALESCE(
                (SELECT range_agg(tstzrange(g.started_at, g.ended_at)) FROM sharing_gaps g
                  WHERE g.user_id = p_subject AND g.circle_id = s.circle_id), '{}'::tstzmultirange)) AS r(span)
        WHERE v.user_id = p_viewer AND v.circle_id = ANY(p_circles)), '{}'::tstzmultirange)
        * location_unpaused_times(p_subject) END
$$;
