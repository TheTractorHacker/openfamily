-- 000434_sharing_gaps.down.sql
DROP TRIGGER IF EXISTS trg_sharing_gaps_member ON circle_members;
DROP TRIGGER IF EXISTS trg_sharing_gaps_pause ON sharing_pauses;
DROP FUNCTION IF EXISTS sharing_gaps_from_member();
DROP FUNCTION IF EXISTS sharing_gaps_from_pause();
DROP FUNCTION IF EXISTS location_visible_times(UUID, UUID, UUID[]);
DROP FUNCTION IF EXISTS location_unpaused_times(UUID);
DROP TABLE IF EXISTS sharing_gaps;
