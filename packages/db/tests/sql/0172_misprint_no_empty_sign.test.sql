-- Tests for migration 0172: a "?" is never read as nothing, and "ي?" between an alef and a ya is the hamza on its seat.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T172', current_date - 5, 'AE/national_bulletin/T172_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.print_vocab (word, n) VALUES ('جومسزقق', 9) ON CONFLICT (word) DO NOTHING;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Damaged"}', ARRAY[35]::smallint[], x.applicant, 'waived'
    FROM _t, (VALUES ('1720001', 'جوم?سزقق'), ('1720002', 'كهرباي?ياتزقق ايروس')) x(no, applicant);
DO $$ DECLARE f record; BEGIN
  ASSERT (SELECT p.state FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1720001') = 'waiting', 'a "?" is not read as nothing';
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1720002';
  ASSERT f.state IN ('accepted', 'proposed') AND f.how = 'rule' AND f.reading = 'كهربائياتزقق ايروس', 'the hamza on its seat, by rule: ' || f.reading || ' ' || COALESCE(f.how, '-');
END $$;
ROLLBACK;
\echo ALL 0172 TESTS PASSED
