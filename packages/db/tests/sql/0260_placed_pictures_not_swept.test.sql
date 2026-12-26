-- Tests for migration 0260: a mark of a form that finds its pictures by position is left alone by the sweep of page pictures; the old form is swept as before.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T260', current_date - 5, 'AE/national_bulletin/T260_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
-- a fingerprint kept from the old rule, carried by two marks of the new form and one of the old; six applicants of the new form share another
INSERT INTO watch.page_image (registry_id, phash, marks) SELECT registry_id, 'f0f0f0f0f0f0f0f0', 9 FROM _t;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction, siglip_embedding)
  SELECT registry_id, current_date - 5, issue_id, '26000' || g, jsonb_build_object('en', 'Mark ' || g), ARRAY[9]::smallint[],
         (ARRAY['Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo', 'Foxtrot', 'Golf', 'Hotel', 'India'])[g], 'waived'::watch.verify_state,
         jsonb_build_object('image_key', 'AE/T260.marks/p' || g || '.png', 'has_image', true,
                            'image_phash', CASE WHEN g <= 3 THEN 'f0f0f0f0f0f0f0f0' ELSE '0f0f0f0f0f0f0f0f' END)
           || CASE WHEN g = 3 THEN '{}'::jsonb ELSE jsonb_build_object('part', 'accepted_2026') END,
         ('[0,0,0,1' || repeat(',0', 764) || ']')::vector
    FROM _t, generate_series(1, 9) g;
DO $$ DECLARE n integer; BEGIN
  n := watch.fn_page_images_sweep((SELECT registry_id FROM _t));
  ASSERT n = 1, 'only the old form''s mark is taken off: ' || n;
  ASSERT NOT (SELECT extraction ? 'image_key' FROM watch.published_mark WHERE application_no = '260003'), 'the old form is swept as before';
  ASSERT (SELECT count(*) FROM watch.published_mark WHERE application_no LIKE '26000_' AND application_no <> '260003' AND extraction ? 'image_key' AND siglip_embedding IS NOT NULL) = 8, 'the eight marks of the new form keep picture and vector, also the two with a kept fingerprint and the six that are the same to the model';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.page_image WHERE phash = '0f0f0f0f0f0f0f0f'), 'a fingerprint shared only in the new form is not kept as a page picture';
END $$;
ROLLBACK;
\echo ALL 0260 TESTS PASSED
