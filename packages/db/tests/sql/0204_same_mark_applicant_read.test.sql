-- Tests for migration 0204: the list of other applications gives the reading in use beside the print, and only then.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000204a00', 'owner_company', '{"en": "Owner 204"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT id, 'T204', current_date - 5, 'AE/national_bulletin/T204_x.zip' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, applicant_read, verify_state, extraction)
  SELECT registry_id, current_date - 5, issue_id, x.no, jsonb_build_object('en', 'Read Test 204'), ARRAY[x.cls]::smallint[], x.applicant, x.read, 'waived'::watch.verify_state, '{}'::jsonb
    FROM _t, (VALUES ('2040001', 35, 'واحات تجربة للاستثمار', NULL),
                     ('2040002', 29, 'واحات تجربة ل?ستثمار', 'واحات تجربة للاستثمار'),
                     ('2040003', 30, 'واحات تجربة للاستثمار', NULL)) x(no, cls, applicant, read);
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000204f01', '00000000-0000-0000-0000-000000204a00', '{"en": "Read Test 204"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000204e01', '00000000-0000-0000-0000-000000204f01', registry_id, '2040001', 'bulk_import', 'free_loaded', '{"en": "Read Test 204"}' FROM _t;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000204a00', true);
DO $$ BEGIN
  ASSERT (SELECT array_agg(application_no ORDER BY application_no) FROM watch.fn_same_mark_others()) = ARRAY['2040002', '2040003'],
    'both other numbers are listed: ' || COALESCE((SELECT string_agg(application_no, ',' ORDER BY application_no) FROM watch.fn_same_mark_others()), 'none');
  ASSERT (SELECT applicant = 'واحات تجربة ل?ستثمار' AND applicant_read = 'واحات تجربة للاستثمار' FROM watch.fn_same_mark_others() WHERE application_no = '2040002'),
    'the print stays as printed and the reading in use is given beside it';
  ASSERT (SELECT applicant_read IS NULL FROM watch.fn_same_mark_others() WHERE application_no = '2040003'), 'a name printed whole has no reading';
END $$;
ROLLBACK;
\echo ALL 0204 TESTS PASSED
