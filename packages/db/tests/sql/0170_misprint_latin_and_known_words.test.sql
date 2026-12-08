-- Tests for migration 0170: the letter behind a "?" is worked out from the Latin spelling printed with it, a word once
-- read is read the same way elsewhere, and a person's reading fills the other lines that print the same.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_print_latin_letter('ني?ين', 'Delicado By Niveen') = 'نيڤين', 'v: ' || COALESCE(watch.fn_print_latin_letter('ني?ين', 'Delicado By Niveen'), 'none');
  ASSERT watch.fn_print_latin_letter('?يليك', 'SHENZHEN PILIK TECHNOLOGY') = 'پيليك', 'p: ' || COALESCE(watch.fn_print_latin_letter('?يليك', 'SHENZHEN PILIK TECHNOLOGY'), 'none');
  ASSERT watch.fn_print_latin_letter('ني?ين', 'Delicado') IS NULL, 'no Latin word fits: nothing is guessed';
  ASSERT watch.fn_print_latin_letter('ني?ين', 'Niveen and Nigeen') IS NULL, 'two letters fit: nothing is guessed';
  ASSERT watch.fn_print_latin_letter('?ي', 'Vi Go Pi') IS NULL, 'a short word is not guessed';
  ASSERT watch.fn_print_latin_letter('ل?ستثمار', 'Wahaat Investment LLC') IS NULL, 'an ordinary Arabic word is not guessed from Latin letters';
END $$;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T170', current_date - 5, 'AE/national_bulletin/T170_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, agent_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.en), ARRAY[35]::smallint[], x.applicant, x.agent, 'waived'
    FROM _t, (VALUES ('1700001', 'Delicado By Niveen', 'ني?ين انترناشونال', NULL),
                     ('1700002', 'Bakrat', 'شركة بكز?رات للتجارة', 'شركة بكز?رات للتجارة'),
                     ('1700003', 'Other', 'مؤسسة بكز?رات', NULL)) x(no, en, applicant, agent);
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, '1700004', '{"en": "No Latin Help"}', ARRAY[35]::smallint[], 'ني?ين للتجارة', 'waived' FROM _t;
DO $$ DECLARE f record; BEGIN
  SELECT p.*, m.applicant_read, m.applicant_name INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1700001';
  ASSERT f.how = 'latin' AND f.state IN ('accepted', 'proposed') AND f.reading = 'نيڤين انترناشونال' AND f.applicant_read IS NULL AND f.applicant_name = 'ني?ين انترناشونال',
    'read from the Latin spelling of the same entry, the print kept: ' || COALESCE(f.reading, 'none') || ' ' || COALESCE(f.how, '-');
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1700004';
  ASSERT f.how = 'known' AND f.state IN ('accepted', 'proposed') AND f.reading = 'نيڤين للتجارة', 'the same word in another place is read the same way: ' || COALESCE(f.reading, 'none') || ' ' || COALESCE(f.how, '-');
  ASSERT (SELECT count(*) FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no IN ('1700002', '1700003') AND p.state = 'waiting') = 3, 'what nothing explains waits';
END $$;
SELECT set_config('t170.lead', platform.fn_staff_invite('lead@x170.test', 'Lead OneSeventy', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x170.test';
SELECT set_config('t170.fix', (SELECT p.id::text FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1700002' AND p.field = 'agent'), false);
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t170.lead'), true);
SELECT watch.fn_print_fix_set(current_setting('t170.fix')::uuid, 'شركة بكزپرات للتجارة');
RESET ROLE;
DO $$ DECLARE f record; BEGIN
  ASSERT (SELECT reading FROM watch.print_word WHERE damaged = 'بكز?رات') = 'بكزپرات', 'the word is remembered';
  SELECT p.*, m.applicant_read INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1700002' AND p.field = 'applicant';
  ASSERT f.state IN ('accepted', 'proposed') AND f.how = 'person' AND f.applicant_read = 'شركة بكزپرات للتجارة', 'the same print in the other field is filled: ' || f.state || ' ' || COALESCE(f.how, '-');
  SELECT p.* INTO f FROM watch.print_fix p JOIN watch.published_mark m ON m.id = p.mark_id WHERE m.application_no = '1700003';
  ASSERT f.state IN ('accepted', 'proposed') AND f.how = 'known' AND f.reading = 'مؤسسة بكزپرات', 'and the word in another name: ' || f.reading || ' ' || COALESCE(f.how, '-');
END $$;
ROLLBACK;
\echo ALL 0170 TESTS PASSED
