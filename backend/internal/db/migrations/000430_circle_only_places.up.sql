-- 000430_circle_only_places.up.sql
-- Places and place alerts for people who belong only to app-made circles
-- (users.family_id NULL). Such a place has circle_id set and family_id NULL;
-- its geofences have family_id NULL and are scoped by the place's circle.
-- Existing rows all have family_id, so nothing is rewritten. Idempotent.
ALTER TABLE places ALTER COLUMN family_id DROP NOT NULL;
ALTER TABLE places DROP CONSTRAINT IF EXISTS places_scope_check;
ALTER TABLE places ADD CONSTRAINT places_scope_check CHECK (family_id IS NOT NULL OR circle_id IS NOT NULL);
ALTER TABLE geofences ALTER COLUMN family_id DROP NOT NULL;
