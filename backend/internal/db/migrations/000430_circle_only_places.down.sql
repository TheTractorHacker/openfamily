-- 000430_circle_only_places.down.sql
-- Circle-only places and their geofences cannot be represented without a
-- family: they are removed before the NOT NULL constraints come back.
DELETE FROM geofences WHERE family_id IS NULL;
DELETE FROM places WHERE family_id IS NULL;
ALTER TABLE places DROP CONSTRAINT IF EXISTS places_scope_check;
ALTER TABLE places ALTER COLUMN family_id SET NOT NULL;
ALTER TABLE geofences ALTER COLUMN family_id SET NOT NULL;
