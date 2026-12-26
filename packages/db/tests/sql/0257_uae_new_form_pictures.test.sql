-- Tests for migration 0257: the new form's picture rule, a logo one applicant files many times stays, and the marks start again once.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE f jsonb; BEGIN
  SELECT x INTO f FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id, jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') x
   WHERE g.code = 'AE' AND s.stream = 'national_bulletin' AND x ->> 'key' = 'accepted_2026';
  ASSERT f -> 'picture' ->> 'by' = 'position' AND f -> 'picture' ->> 'at' = 'mark', 'the form finds its pictures by position';
  ASSERT f -> 'picture' -> 'not' @> '[[2881, 547]]'::jsonb, 'never the heading';
  ASSERT f -> 'pairs' IS NOT NULL AND f ->> 'layout' = 'pairs', 'the rest of the form stands';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T257', current_date - 5, 'AE/national_bulletin/T257_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
-- six marks of one applicant carry its logo; a seventh mark was refused once the old way
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction, siglip_embedding)
  SELECT registry_id, current_date - 5, issue_id, '25700' || g, jsonb_build_object('en', 'Mark ' || g), ARRAY[9]::smallint[], 'One Applicant Company', 'waived'::watch.verify_state,
         CASE WHEN g <= 6 THEN jsonb_build_object('part', 'accepted_2026', 'image_key', 'AE/T257.marks/p' || g || '.png', 'image_phash', 'cccccccccccccccc', 'has_image', true)
              ELSE jsonb_build_object('part', 'accepted_2026', 'image_rejected', jsonb_build_object('key', 'AE/T257.marks/p7.png', 'reason', 'page_image', 'times', 2)) END,
         CASE WHEN g <= 6 THEN ('[0,0,1' || repeat(',0', 765) || ']')::vector END
    FROM _t, generate_series(1, 7) g;
DO $$ DECLARE n integer; BEGIN
  ASSERT watch.fn_page_images_sweep((SELECT registry_id FROM _t)) = 0, 'one applicant''s logo on six marks is not the page''s';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.page_image WHERE phash = 'cccccccccccccccc'), 'and its fingerprint is not kept';
  ASSERT (SELECT count(*) FROM watch.published_mark WHERE application_no LIKE '25700_' AND extraction ? 'image_key') = 6, 'the six keep their picture';
  INSERT INTO watch.page_image (registry_id, phash, marks, found_at) SELECT registry_id, 'dddddddddddddddd', 9, DATE '2026-12-10' FROM _t;
  INSERT INTO watch.page_image (registry_id, phash, marks, found_at) SELECT registry_id, 'eeeeeeeeeeeeeeee', 9, DATE '2026-11-10' FROM _t;
  n := watch.fn_pictures_again_0257();
  ASSERT n >= 7, 'the new form''s marks start again: ' || n;
  ASSERT NOT EXISTS (SELECT 1 FROM watch.published_mark WHERE application_no LIKE '25700_' AND (extraction ? 'image_key' OR extraction ? 'image_rejected' OR extraction ? 'image_phash' OR siglip_embedding IS NOT NULL)), 'no picture, no refusal, no vector';
  ASSERT (SELECT extraction ->> 'part' FROM watch.published_mark WHERE application_no = '257001') = 'accepted_2026', 'the mark itself is untouched';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.page_image WHERE phash = 'dddddddddddddddd'), 'a fingerprint found since 7 Dec is forgotten';
  ASSERT EXISTS (SELECT 1 FROM watch.page_image WHERE phash = 'eeeeeeeeeeeeeeee'), 'an older one stays';
  ASSERT EXISTS (SELECT 1 FROM platform.job WHERE dedupe_key = 'watch.mark_pictures:recut0257:' || (SELECT issue_id FROM _t)), 'the issue is cut again';
END $$;
ROLLBACK;
\echo ALL 0257 TESTS PASSED
