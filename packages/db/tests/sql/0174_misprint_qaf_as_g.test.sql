-- Tests for migration 0174: "ق" is also the Latin "g", so "شوقرهاي?" beside "SUGARHIVE" is read.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_print_latin_letter('شوقرهاي?', 'SUGARHIVE') = 'شوقرهايڤ', 'sugarhive: ' || COALESCE(watch.fn_print_latin_letter('شوقرهاي?', 'SUGARHIVE'), 'none');
  ASSERT watch.fn_print_latin_letter('ني?ين', 'Delicado By Niveen') = 'نيڤين', 'the earlier case still reads';
  ASSERT watch.fn_print_latin_letter('ني?ين', 'Delicado') IS NULL AND watch.fn_print_latin_letter('?ي', 'Vi Go Pi') IS NULL, 'and nothing is guessed without a fit';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T174', current_date - 5, 'AE/national_bulletin/T174_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, '1740001', '{"en": "SUGARHIVE", "ar": "شوقرهاي?"}', ARRAY[43]::smallint[], 'شركة المحيط الازرق لتقديم الوجبات', 'waived' FROM _t;
DO $$ DECLARE f record; BEGIN
  SELECT p.*, m.wording_read, m.mark_text INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1740001';
  ASSERT f.field = 'wording' AND f.state IN ('accepted', 'proposed') AND f.how = 'latin' AND f.reading = 'شوقرهايڤ' AND f.wording_read IS NULL AND f.mark_text ->> 'ar' = 'شوقرهاي?', 'the wording is read, the print kept: ' || f.reading || ' ' || COALESCE(f.how, '-');
END $$;
ROLLBACK;
\echo ALL 0174 TESTS PASSED
