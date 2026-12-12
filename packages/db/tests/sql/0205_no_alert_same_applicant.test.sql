-- Tests for migration 0205: no alert for the account's own other application (same applicant as printed, same wording);
-- another applicant with the same wording still alerts.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000205a00', 'owner_company', '{"en": "Owner 205"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T205', current_date - 5, 'AE/national_bulletin/T205_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', 'Own Test 205'), ARRAY[x.cls]::smallint[], x.applicant, 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('2050001', 35, 'Owner Two Zero Five LLC'),
                     ('2050002', 29, 'owner two zero five l.l.c'),
                     ('2050003', 30, 'Somebody Else 205')) x(no, cls, applicant);
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000205f01', '00000000-0000-0000-0000-000000205a00', '{"en": "Own Test 205"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000205e01', '00000000-0000-0000-0000-000000205f01', registry_id, '2050001', 'bulk_import', 'free_loaded', '{"en": "Own Test 205"}' FROM _t;
DO $$ DECLARE v_run uuid; c2 uuid; c3 uuid; v_reg uuid; n integer; BEGIN
  SELECT registry_id INTO v_reg FROM _t;
  ASSERT watch.fn_same_applicant_mark('00000000-0000-0000-0000-000000205e01', (SELECT id FROM watch.published_mark WHERE application_no = '2050002')), 'the same applicant and wording is the owner''s own';
  ASSERT NOT watch.fn_same_applicant_mark('00000000-0000-0000-0000-000000205e01', (SELECT id FROM watch.published_mark WHERE application_no = '2050003')), 'another applicant is not';
  ASSERT NOT watch.fn_same_applicant_mark('00000000-0000-0000-0000-000000205e01', (SELECT id FROM watch.published_mark WHERE application_no = '2050001')), 'the record''s own number is not this case';
  INSERT INTO watch.comparison_run (issue_id, engine_version) SELECT issue_id, 'test-205' FROM _t RETURNING id INTO v_run;
  INSERT INTO watch.candidate (run_id, published_mark_id, record_id, score, explanation)
    SELECT v_run, id, '00000000-0000-0000-0000-000000205e01', 1, '{"band": "very_high"}' FROM watch.published_mark WHERE application_no = '2050002' RETURNING id INTO c2;
  INSERT INTO watch.candidate (run_id, published_mark_id, record_id, score, explanation)
    SELECT v_run, id, '00000000-0000-0000-0000-000000205e01', 1, '{"band": "very_high"}' FROM watch.published_mark WHERE application_no = '2050003' RETURNING id INTO c3;
  INSERT INTO watch.alert (candidate_id, record_id, registry_id, account_id, risk_band, opposition_deadline)
  VALUES (c2, '00000000-0000-0000-0000-000000205e01', v_reg, '00000000-0000-0000-0000-000000205a00', 'very_high', current_date + 25);
  GET DIAGNOSTICS n = ROW_COUNT;
  ASSERT n = 0 AND NOT EXISTS (SELECT 1 FROM watch.alert WHERE candidate_id = c2), 'no alert for the owner''s own other application';
  ASSERT EXISTS (SELECT 1 FROM watch.own_filing_suppression s JOIN watch.published_mark m ON m.id = s.published_mark_id WHERE m.application_no = '2050002'), 'and it is noted as the owner''s own';
  INSERT INTO watch.alert (candidate_id, record_id, registry_id, account_id, risk_band, opposition_deadline)
  VALUES (c3, '00000000-0000-0000-0000-000000205e01', v_reg, '00000000-0000-0000-0000-000000205a00', 'very_high', current_date + 25);
  ASSERT EXISTS (SELECT 1 FROM watch.alert WHERE candidate_id = c3), 'another applicant with the same wording still alerts';
END $$;
ROLLBACK;
\echo ALL 0205 TESTS PASSED
