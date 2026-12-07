-- Tests for migration 0166: dots, spaces and letter forms in the applicant's name, and a wording printed in one
-- script only, no longer hide another application of the same mark; another company still does.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000166a00', 'owner_company', '{"en": "Owner 166"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, past) SELECT id, 'T166', current_date - 5, 'AE/national_bulletin/T166_x.zip', true FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state)
  SELECT registry_id, current_date - 5, issue_id, x.no, x.mark::jsonb, ARRAY[x.cls]::smallint[], x.applicant, 'waived' FROM _t,
    (VALUES ('1660001', '{"en": "Selekt Test"}', 35, U&'\0648\0627\062D\0627\062A 166 \0634.\0630.\0645.\0645'),
            ('1660002', '{"en": "Selekt Test", "ar": "سيليكت"}', 29, U&'\0648\0627\062D\0627\062A 166 \0634 \0630 \0645 \0645'),
            ('1660003', '{"en": "SELEKT TEST"}', 30, U&'\0648\0627\062D\0627\062A  166 - \0634.\0630.\0645.\0645.'),
            ('1660004', '{"en": "Selekt Test"}', 31, U&'\0648\0627\062D\0627\062A 166 \0627\0644\062A\062C\0627\0631\064A\0629 \0634.\0630.\0645.\0645'),
            ('1660005', '{"en": "Other Words"}', 32, U&'\0648\0627\062D\0627\062A 166 \0634.\0630.\0645.\0645')) x(no, mark, cls, applicant);
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000166f01', '00000000-0000-0000-0000-000000166a00', '{"en": "Selekt Test"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000166e01', '00000000-0000-0000-0000-000000166f01', registry_id, '1660001', 'bulk_import', 'free_loaded', '{"en": "Selekt Test"}' FROM _t;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000166a00', true);
DO $$ BEGIN
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others()) = ARRAY['1660002', '1660003'],
    'dots, spaces and a wording in one script are the same mark; another company name and other words are not: '
    || COALESCE((SELECT string_agg(application_no, ',' ORDER BY application_no) FROM watch.fn_same_mark_others()), 'none');
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0166 TESTS PASSED
