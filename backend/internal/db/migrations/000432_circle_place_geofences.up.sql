-- 000432_circle_place_geofences.up.sql
-- Arrive/leave alerts on a circle place belong to that circle, also when the
-- place was made by someone who has a family. Such geofences were stored with
-- the family's id, so circle members outside the family were never told.
-- family_id NULL means "scoped by the place's circle" (see 000430).
-- Geofences on family-wide places (circle_id NULL) are not touched. Idempotent.
UPDATE geofences g SET family_id = NULL
FROM places p
WHERE p.id = g.place_id AND p.circle_id IS NOT NULL AND g.family_id IS NOT NULL;
