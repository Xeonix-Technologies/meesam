-- Tests for migration 0167: a hyphen or a run of spaces in a printed wording is not a different mark.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_normalise_latin('Oro - Selekt') = 'oro selekt', 'a sign between words leaves one space: [' || watch.fn_normalise_latin('Oro - Selekt') || ']';
  ASSERT watch.fn_normalise_latin('  ORO   SELEKT. ') = 'oro selekt', 'runs of spaces are joined';
  ASSERT watch.fn_normalise_arabic(U&'\0648\0627\062D\0627\062A - \0645\064A\0633\0645') = U&'\0648\0627\062D\0627\062A \0645\064A\0633\0645', 'in Arabic too';
  ASSERT watch.fn_wording_key('oro selekt') = watch.fn_wording_key('oroselekt') AND watch.fn_wording_key('') IS NULL, 'the same letters whatever the spaces';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000167a00', 'owner_company', '{"en": "Owner 167"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, past) SELECT id, 'T167', current_date - 5, 'AE/national_bulletin/T167_x.zip', true FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', x.mark), ARRAY[x.cls]::smallint[], 'Wahaat 167 LLC', 'waived' FROM _t,
    (VALUES ('1670001', 'Sel Test', 35), ('1670002', 'Sel - Test', 32), ('1670003', 'SelTest', 29), ('1670004', 'Sel Tests', 30)) x(no, mark, cls);
DO $$ BEGIN ASSERT (SELECT mark_text_norm ->> 'en' FROM watch.published_mark WHERE application_no = '1670002') = 'sel test', 'stored with one space'; END $$;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000167f01', '00000000-0000-0000-0000-000000167a00', '{"en": "Sel Test"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000167e01', '00000000-0000-0000-0000-000000167f01', registry_id, '1670001', 'bulk_import', 'free_loaded', '{"en": "Sel Test"}' FROM _t;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000167a00', true);
DO $$ BEGIN
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others()) = ARRAY['1670002', '1670003'],
    'a hyphen or no space is the same wording; another word is not: ' || COALESCE((SELECT string_agg(application_no, ',' ORDER BY application_no) FROM watch.fn_same_mark_others()), 'none');
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0167 TESTS PASSED
