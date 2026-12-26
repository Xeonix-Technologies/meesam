-- Tests for migration 0256: an issue that prints its last day to oppose carries that day; one of such a form with no day read carries none;
-- any other issue is reckoned from the registry's profile as before.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key)
             SELECT id, x.no, x.d, 'AE/national_bulletin/' || x.no || '_x.zip' FROM s, (VALUES ('T256A', current_date - 3), ('T256B', current_date - 4), ('T256C', current_date - 5)) x(no, d) RETURNING id, issue_no)
  SELECT i.id AS issue_id, i.issue_no, s.registry_id FROM i, s;
-- A: the new form, its marks printing a day (two days, the earlier one counts); B: the new form, no day read; C: the old form
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 3, issue_id, '2560001', '{"en": "Alpha"}'::jsonb, ARRAY[5]::smallint[], 'Applicant 256', 'waived'::watch.verify_state,
         jsonb_build_object('part', 'accepted_2026', 'other', jsonb_build_object('oppose_until', to_char(current_date + 40, 'DD-MM-YYYY'), 'oppose_days', '43')) FROM _t WHERE issue_no = 'T256A'
  UNION ALL
  SELECT registry_id, current_date - 3, issue_id, '2560002', '{"en": "Beta"}'::jsonb, ARRAY[5]::smallint[], 'Applicant 256', 'waived'::watch.verify_state,
         jsonb_build_object('part', 'accepted_2026', 'other', jsonb_build_object('oppose_until', to_char(current_date + 47, 'DD-MM-YYYY'))) FROM _t WHERE issue_no = 'T256A'
  UNION ALL
  SELECT registry_id, current_date - 4, issue_id, '2560003', '{"en": "Gamma"}'::jsonb, ARRAY[5]::smallint[], 'Applicant 256', 'waived'::watch.verify_state,
         jsonb_build_object('part', 'accepted_2026', 'other', jsonb_build_object('oppose_until', 'not a day')) FROM _t WHERE issue_no = 'T256B'
  UNION ALL
  SELECT registry_id, current_date - 5, issue_id, '2560004', '{"en": "Delta"}'::jsonb, ARRAY[5]::smallint[], 'Applicant 256', 'waived'::watch.verify_state,
         jsonb_build_object('part', 'accepted') FROM _t WHERE issue_no = 'T256C';
DO $$ DECLARE g uuid := (SELECT registry_id FROM _t LIMIT 1); v_old date;
BEGIN
  ASSERT EXISTS (SELECT 1 FROM watch.publication_source s, jsonb_array_elements(s.fetch_spec #> '{read,forms}') f, jsonb_array_elements(f #> '{pairs,closing}') c
                  WHERE s.registry_id = g AND f ->> 'key' = 'accepted_2026' AND c ->> 'field' = 'oppose_until'), 'the UAE''s new form is set to print its last day (0252)';
  ASSERT watch.fn_printed_oppose_until(g, current_date - 3) = current_date + 40, 'the printed day is read, the earlier of two';
  ASSERT watch.fn_opposition_deadline(g, current_date - 3) = current_date + 40, 'and it is the last day Meesam shows';
  ASSERT watch.fn_prints_oppose_until(g, current_date - 4) AND watch.fn_printed_oppose_until(g, current_date - 4) IS NULL, 'a form that prints its day, none read';
  ASSERT watch.fn_opposition_deadline(g, current_date - 4) IS NULL, 'then Meesam shows no day of its own working out';
  ASSERT NOT watch.fn_prints_oppose_until(g, current_date - 5), 'the old form prints none';
  SELECT CASE WHEN COALESCE((p.rules #>> '{timers,oppose,verified}')::boolean, false) AND p.rules #>> '{timers,oppose,days}' IS NOT NULL
              THEN current_date - 5 + (p.rules #>> '{timers,oppose,days}')::integer END INTO v_old FROM registry.fn_current_profile(g, current_date - 5) p;
  ASSERT watch.fn_opposition_deadline(g, current_date - 5) IS NOT DISTINCT FROM v_old, 'an old-form issue is reckoned from the profile as before';
  ASSERT watch.fn_opposition_deadline(g, current_date - 300) IS NOT DISTINCT FROM
         (SELECT CASE WHEN COALESCE((p.rules #>> '{timers,oppose,verified}')::boolean, false) AND p.rules #>> '{timers,oppose,days}' IS NOT NULL
                      THEN current_date - 300 + (p.rules #>> '{timers,oppose,days}')::integer END FROM registry.fn_current_profile(g, current_date - 300) p), 'and so is a day with no issue at all';
END $$;
ROLLBACK;
\echo ALL 0256 TESTS PASSED
