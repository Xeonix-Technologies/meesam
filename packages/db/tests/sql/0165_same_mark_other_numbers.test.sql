-- Tests for migration 0165: an account sees the other numbers the registry printed for a mark it holds (same printed
-- applicant, same wording), can hide one, and is told when a new one is printed. Never another applicant's marks.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000165a00', 'owner_company', '{"en": "Owner 165"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000165b00', 'owner_company', '{"en": "Other Owner 165"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T165', current_date - 5, 'AE/national_bulletin/T165_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.mark), ARRAY[x.cls]::smallint[], x.applicant, x.state::watch.verify_state, '{"filing_date": "2026-08-10"}'::jsonb
    FROM _t, (VALUES ('1650001', 'Oro Test', 35, 'Oro Foods 165 LLC', 'waived'),
                     ('1650002', 'Oro Test', 29, 'oro  foods 165 llc', 'human_verified'),
                     ('1650003', 'Oro Test', 30, 'Oro Foods 165 LLC', 'ai_extracted'),
                     ('1650004', 'Oro Test', 31, 'Somebody Else 165', 'waived'),
                     ('1650005', 'Another Word', 32, 'Oro Foods 165 LLC', 'waived')) x(no, mark, cls, applicant, state);
-- the owner holds the class 35 application
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000165f01', '00000000-0000-0000-0000-000000165a00', '{"en": "Oro Test"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000165e01', '00000000-0000-0000-0000-000000165f01', registry_id, '1650001', 'bulk_import', 'free_loaded', '{"en": "Oro Test"}' FROM _t;
SELECT set_config('t165.other', (SELECT id::text FROM watch.published_mark WHERE application_no = '1650004'), false);
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000165a00', true);
DO $$ DECLARE code text := ''; BEGIN
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others()) = ARRAY['1650002'],
    'only the same applicant and wording, accepted, under another number: ' || COALESCE((SELECT string_agg(application_no, ',') FROM watch.fn_same_mark_others()), 'none');
  ASSERT (SELECT record_id = '00000000-0000-0000-0000-000000165e01' AND classes = ARRAY[29]::smallint[] AND issue_no = 'T165' AND filing_date = DATE '2026-08-10'
            FROM watch.fn_same_mark_others('00000000-0000-0000-0000-000000165e01')), 'with its details, for the one record';
  BEGIN PERFORM watch.fn_same_mark_dismiss(current_setting('t165.other')::uuid); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a number that is not on the list cannot be hidden: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_same_mark_dismiss(NULL); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'no number said: nothing is hidden: ' || code;
  ASSERT (SELECT count(*) FROM watch.fn_same_mark_others()) = 1, 'and the list is as it was';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000165b00', true);
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.fn_same_mark_others()) = 0, 'another account sees none of them'; END $$;
RESET ROLE;
-- a new one printed in a current issue is told once; one in a past issue is listed, not announced
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, '1650006', '{"en": "Oro Test"}', ARRAY[43]::smallint[], 'Oro Foods 165 LLC', 'waived' FROM _t;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.record_news WHERE account_id = '00000000-0000-0000-0000-000000165a00' AND part = 'same_mark' AND number_key = '1650006' AND told AND mailed_at IS NULL) = 1, 'told once, to be e-mailed';
  ASSERT (SELECT count(*) FROM platform.notification WHERE account_id = '00000000-0000-0000-0000-000000165a00' AND kind = 'registry_news' AND payload ->> 'part' = 'same_mark') = 1, 'and noted in the application';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE account_id = '00000000-0000-0000-0000-000000165b00') = 0, 'nobody else is told';
END $$;
UPDATE watch.published_mark SET classes = ARRAY[43, 44]::smallint[], verify_state = 'human_verified' WHERE application_no = '1650006';
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.record_news WHERE part = 'same_mark' AND number_key = '1650006') = 1, 'not told twice'; END $$;
UPDATE watch.publication_issue SET past = true WHERE id = (SELECT issue_id FROM _t);
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, '1650007', '{"en": "Oro Test"}', ARRAY[5]::smallint[], 'Oro Foods 165 LLC', 'waived' FROM _t;
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.record_news WHERE part = 'same_mark' AND number_key = '1650007') = 0, 'a past issue is not announced'; END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000165a00', true);
DO $$ BEGIN
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others()) = ARRAY['1650002', '1650006', '1650007'], 'all three are listed';
  PERFORM watch.fn_same_mark_dismiss((SELECT mark_id FROM watch.fn_same_mark_others() WHERE application_no = '1650007'));
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others()) = ARRAY['1650002', '1650006'], '"not mine" hides it for good';
END $$;
RESET ROLE;
-- once the account holds the number, it leaves the list
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000165f02', '00000000-0000-0000-0000-000000165a00', '{"en": "Oro Test"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000165e02', '00000000-0000-0000-0000-000000165f02', registry_id, '1650002', 'bulk_import', 'free_loaded', '{"en": "Oro Test"}' FROM _t;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000165a00', true);
DO $$ BEGIN ASSERT (SELECT array_agg(application_no) FROM watch.fn_same_mark_others()) = ARRAY['1650006'], 'held already: no longer listed'; END $$;
RESET ROLE;
-- where the re-use register does not allow showing, nothing is listed
UPDATE watch.reuse_register SET may_show = false WHERE registry_id = (SELECT registry_id FROM _t);
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000165a00', true);
DO $$ BEGIN ASSERT (SELECT count(*) FROM watch.fn_same_mark_others()) = 0, 'not shown against the re-use register'; END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0165 TESTS PASSED
