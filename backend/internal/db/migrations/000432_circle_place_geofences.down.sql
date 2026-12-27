-- 000432_circle_place_geofences.down.sql
-- Back to the earlier rule: a geofence on a circle place is a family geofence
-- when its creator and the person it is about are in the family that owns the
-- place. Families that hold no
-- plaintext on the server are left alone: the database refuses such rows.
UPDATE geofences g SET family_id = p.family_id
FROM places p, users u
WHERE p.id = g.place_id AND p.circle_id IS NOT NULL AND p.family_id IS NOT NULL
  AND g.family_id IS NULL
  AND u.id = g.created_by AND u.family_id = p.family_id
  AND (g.user_id IS NULL OR EXISTS (SELECT 1 FROM users t WHERE t.id = g.user_id AND t.family_id = p.family_id))
  AND NOT e2ee_plaintext_blocked(p.family_id);
