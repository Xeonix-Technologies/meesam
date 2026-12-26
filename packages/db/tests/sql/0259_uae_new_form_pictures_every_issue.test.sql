-- Tests for migration 0259: an issue of the new form whose marks have no picture is queued for cutting; one whose marks all have one is not.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, x, current_date - 5, 'AE/national_bulletin/' || x || '_x.zip' FROM s, unnest(ARRAY['T259A', 'T259B']) x RETURNING id, issue_no)
  SELECT i.id AS issue_id, i.issue_no, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, '2590' || right(issue_no, 1), jsonb_build_object('en', 'Mark'), ARRAY[9]::smallint[], 'Client', 'waived'::watch.verify_state,
         CASE WHEN issue_no = 'T259A' THEN jsonb_build_object('part', 'accepted_2026')
              ELSE jsonb_build_object('part', 'accepted_2026', 'image_key', 'AE/T259.marks/p1.png') END
    FROM _t;
DO $$ BEGIN
  ASSERT watch.fn_pictures_missing_0259() >= 1, 'issues are queued';
  ASSERT EXISTS (SELECT 1 FROM platform.job WHERE dedupe_key = 'watch.mark_pictures:recut0259:' || (SELECT issue_id FROM _t WHERE issue_no = 'T259A')), 'the issue without pictures is queued';
  ASSERT NOT EXISTS (SELECT 1 FROM platform.job WHERE dedupe_key = 'watch.mark_pictures:recut0259:' || (SELECT issue_id FROM _t WHERE issue_no = 'T259B')), 'the issue whose marks have their picture is not';
END $$;
ROLLBACK;
\echo ALL 0259 TESTS PASSED
