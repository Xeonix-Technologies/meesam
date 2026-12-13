\set ON_ERROR_STOP on
-- Tests for migration 0212: a trademark's own publication page is listed for its Documents tab.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000212a00', 'owner_company', '{"en": "Owner 212"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000212b00', 'owner_company', '{"en": "Other Owner 212"}', 'AE', now(), 'staff', 'verified');
UPDATE watch.publication_source s SET shown_to_accounts = true, active = true FROM registry.registry g WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin';
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key)
             SELECT s.id, v.no, current_date - v.d, 'AE/national_bulletin/' || v.no || '.zip' FROM s, (VALUES ('T212-NOW', 5), ('T212-MINE', 200), ('T212-OLD', 300)) v(no, d) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT DISTINCT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, published_on, issue_id, x.no, jsonb_build_object('en', x.mark), '{35}', 'Holder 212 LLC', 'waived'::watch.verify_state, jsonb_build_object('file', 'accepted.pdf', 'page', x.page)
    FROM _t JOIN (VALUES ('T212-MINE', '2120001', 'Mine 212', '12'), ('T212-OLD', '2120009', 'Unrelated 212', '3')) x(issue, no, mark, page) ON x.issue = _t.issue_no;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000212f01', '00000000-0000-0000-0000-000000212a00', '{"en": "Mine 212"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000212e01', '00000000-0000-0000-0000-000000212f01', registry_id, '2120001', 'bulk_import', 'paid', '{"en": "Mine 212"}' FROM _t LIMIT 1;
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000212e01';
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000212a00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_record_publication_pages('00000000-0000-0000-0000-000000212e01')) = 1, 'one publication page for the trademark';
  ASSERT (SELECT issue_no = 'T212-MINE' AND page = '12' AND mark_id = (SELECT (items -> 0 ->> 'mark')::uuid FROM watch.fn_account_issues() WHERE issue_no = 'T212-MINE')
            FROM watch.fn_record_publication_pages('00000000-0000-0000-0000-000000212e01')), 'its issue, its page and the mark to open';
  ASSERT watch.fn_account_mark_page((SELECT mark_id FROM watch.fn_record_publication_pages('00000000-0000-0000-0000-000000212e01'))) IS NULL, 'the page opens through the same gate (not cut yet)';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000212b00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_record_publication_pages('00000000-0000-0000-0000-000000212e01')) = 0, 'another account gets nothing for this trademark';
END $$;
RESET ROLE;
UPDATE core.record SET activated_at = NULL WHERE id = '00000000-0000-0000-0000-000000212e01';
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000212a00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_record_publication_pages('00000000-0000-0000-0000-000000212e01')) = 0, 'a trademark that is not active shows no page';
END $$;
RESET ROLE;
\echo ALL 0212 TESTS PASSED
ROLLBACK;
