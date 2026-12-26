-- Tests for migration 0161: a picture shared by many marks is the page's and is taken off, with what was built on it.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T161', current_date - 5, 'AE/national_bulletin/T161_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
-- six marks of six applicants carry the same heading picture, one carries its own (since 0257 a page picture is one that different applicants share)
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction, siglip_embedding)
  SELECT registry_id, current_date - 5, issue_id, '16100' || g, jsonb_build_object('en', 'Mark ' || g), ARRAY[9]::smallint[], (ARRAY['Alpha', 'Bravo', 'Charlie', 'Delta', 'Echo', 'Foxtrot', 'Golf'])[g], 'waived'::watch.verify_state,
         jsonb_build_object('image_key', 'AE/T161.marks/p' || g || '.png', 'image_phash', CASE WHEN g <= 6 THEN 'aaaaaaaaaaaaaaaa' ELSE 'bbbbbbbbbbbbbbbb' END, 'has_image', true),
         (CASE WHEN g <= 6 THEN '[1' || repeat(',0', 767) || ']' ELSE '[0,1' || repeat(',0', 766) || ']' END)::vector
    FROM _t, generate_series(1, 7) g;
INSERT INTO watch.bench_image (key) VALUES ('AE/T161.marks/p1.png');
INSERT INTO watch.bench_pair (source, ref, a_text, b_text, a_image_key, b_image_key, expected) VALUES ('uae', 'label:t161', '{}', '{}', 'AE/T161.marks/p1.png', 'AE/T161.marks/p7.png', 'alert');
DO $$ DECLARE n integer; BEGIN
  n := watch.fn_page_images_sweep((SELECT registry_id FROM _t));
  ASSERT n = 6, 'six page pictures taken off: ' || n;
  ASSERT NOT EXISTS (SELECT 1 FROM watch.published_mark WHERE application_no BETWEEN '161001' AND '161006' AND (extraction ? 'image_key' OR siglip_embedding IS NOT NULL)), 'their picture and vectors are gone';
  ASSERT (SELECT extraction #>> '{image_rejected,times}' FROM watch.published_mark WHERE application_no = '161001') = '1', 'refused once, kept as refused';
  ASSERT (SELECT extraction ? 'image_key' FROM watch.published_mark WHERE application_no = '161007'), 'a mark''s own picture stays';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.bench_pair WHERE ref = 'label:t161') AND NOT EXISTS (SELECT 1 FROM watch.bench_image WHERE key = 'AE/T161.marks/p1.png'), 'bench pairs with it go';
  ASSERT EXISTS (SELECT 1 FROM watch.page_image WHERE phash = 'aaaaaaaaaaaaaaaa'), 'the fingerprint is kept';
  ASSERT watch.fn_page_images_sweep((SELECT registry_id FROM _t)) = 0, 'a second sweep finds nothing more';
END $$;
ROLLBACK;
\echo ALL 0161 TESTS PASSED
