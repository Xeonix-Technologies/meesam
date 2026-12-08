-- Tests for migration 0171: a damaged word is read as the word the registry printed whole elsewhere, when each "?" is
-- one of the signs known to be lost; stops come back between single letters; a person's short word is remembered.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, x.no, current_date - x.d, 'AE/national_bulletin/' || x.no || '_x.zip' FROM s, (VALUES ('T171A', 40), ('T171B', 5)) x(no, d) RETURNING id, issue_no)
  SELECT i.id AS issue_id, i.issue_no, s.registry_id FROM i, s;
-- an earlier issue prints the words whole
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state)
  SELECT registry_id, current_date - 40, issue_id, x.no, '{"en": "Whole"}', ARRAY[35]::smallint[], x.applicant, x.agent, 'waived'
    FROM _t, (VALUES ('1710001', 'زدقزق بلاتفورمزق', 'مكتب زدق للاستشاراتزق القانونيةزق'),
                     ('1710002', 'كهربائياتزق الخليج', 'مكتب آخر للاستشاراتزق القانونيةزق'),
                     ('1710003', 'بيتزقق', 'بكتزقق')) x(no, applicant, agent) WHERE issue_no = 'T171A';
DO $$ BEGIN
  ASSERT (SELECT n FROM watch.print_vocab WHERE word = 'القانونيةزق') = 2, 'the words printed whole are counted';
END $$;
-- a later issue prints them with "?"
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, '{"en": "Damaged"}', ARRAY[35]::smallint[], x.applicant, x.agent, 'waived'
    FROM _t, (VALUES ('1710011', 'جيفي ب?تفورمزق', 'شتروهال ل?ستشاراتزق القانون?ةزق'),
                     ('1710012', 'كهرباي?ياتزق ايروس', NULL),
                     ('1710013', 'مصنع الالواح ذ?م?م', NULL),
                     ('1710014', 'ب?تزقق للتجارة', NULL),
                     ('1710015', 'جورج ?ي للترفيه', NULL),
                     ('1710016', 'سي ?ي القابضة', NULL)) x(no, applicant, agent) WHERE issue_no = 'T171B';
DO $$ DECLARE f record; BEGIN
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1710011' AND p.field = 'agent';
  ASSERT f.state IN ('accepted', 'proposed') AND f.how = 'elsewhere' AND f.reading = 'شتروهال للاستشاراتزق القانونيةزق', 'the joined lam-alef and the other keyboard''s ya: ' || f.reading || ' ' || COALESCE(f.how, '-');
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1710011' AND p.field = 'applicant';
  ASSERT f.state IN ('accepted', 'proposed') AND f.reading = 'جيفي بلاتفورمزق', 'a foreign word printed whole elsewhere: ' || f.reading;
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1710012';
  ASSERT f.state IN ('accepted', 'proposed') AND f.reading = 'كهربائياتزق ايروس', 'the hamza of a ya: ' || f.reading;
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1710013';
  ASSERT f.state IN ('accepted', 'proposed') AND f.reading = 'مصنع الالواح ذ.م.م', 'the stops between single letters: ' || f.reading;
  ASSERT (SELECT p.state FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1710014') = 'waiting', 'two printed words fit equally: it waits';
  ASSERT (SELECT count(*) FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no IN ('1710015', '1710016') AND p.state = 'waiting') = 2, 'a short word is not guessed';
  ASSERT (SELECT m.applicant_name FROM watch.published_mark m WHERE m.application_no = '1710012') = 'كهرباي?ياتزق ايروس', 'the print is kept';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.print_vocab WHERE word IN ('ياتزق', 'تفورمزق')), 'pieces of a damaged word are not counted as words';
END $$;
-- a short word typed once by the lead reads the other lines that print it
SELECT set_config('t171.lead', platform.fn_staff_invite('lead@x171.test', 'Lead OneSeventyOne', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x171.test';
SELECT set_config('t171.fix', (SELECT p.id::text FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1710015'), false);
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t171.lead'), true);
SELECT watch.fn_print_fix_set(current_setting('t171.fix')::uuid, 'جورج ڤي للترفيه');
RESET ROLE;
DO $$ DECLARE f record; BEGIN
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1710016';
  ASSERT f.state IN ('accepted', 'proposed') AND f.how = 'known' AND f.reading = 'سي ڤي القابضة', 'the short word is read as the lead typed it: ' || f.reading || ' ' || COALESCE(f.how, '-');
END $$;
ROLLBACK;
\echo ALL 0171 TESTS PASSED
