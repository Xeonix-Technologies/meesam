-- Tests for migration 0162: "امآ" stored for "الأ" is corrected, the old wording kept.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T162', current_date - 5, 'AE/national_bulletin/T162_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, '1620001', '{"en": "AMERICAN CARS", "ar": "السيارات امآمريكية"}', ARRAY[12]::smallint[], 'Client', 'waived'::watch.verify_state, '{}' FROM _t;
\i packages/db/migrations/0162_fix_stored_lam_alef.sql
DO $$ DECLARE m record; BEGIN
  SELECT * INTO m FROM watch.published_mark WHERE application_no = '1620001' AND issue_id = (SELECT issue_id FROM _t);
  ASSERT m.mark_text ->> 'ar' = 'السيارات الأمريكية', 'corrected: ' || (m.mark_text ->> 'ar');
  ASSERT m.extraction -> 'text_before_0162' ->> 'ar' = 'السيارات امآمريكية', 'the wording before is kept';
  ASSERT m.mark_text_norm ->> 'ar' NOT LIKE '%امآ%', 'the normalised wording follows';
END $$;
ROLLBACK;
\echo ALL 0162 TESTS PASSED
