-- Tests for migration 0207: an account opens the cut page of a mark on its own Publications list, and of no other mark.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000207a00', 'owner_company', '{"en": "Owner 207"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000207b00', 'owner_company', '{"en": "Other Owner 207"}', 'AE', now(), 'staff', 'verified');
UPDATE watch.publication_source s SET shown_to_accounts = true, active = true FROM registry.registry g WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin';
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key)
             SELECT s.id, v.no, current_date - v.d, 'AE/national_bulletin/' || v.no || '.zip' FROM s, (VALUES ('T207-NOW', 5), ('T207-MINE', 200), ('T207-OLD', 300)) v(no, d) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT DISTINCT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, published_on, issue_id, x.no, jsonb_build_object('en', x.mark), '{35}', 'Holder 207 LLC', 'waived'::watch.verify_state, jsonb_build_object('file', 'accepted.pdf', 'page', x.page)
    FROM _t JOIN (VALUES ('T207-MINE', '2070001', 'Mine 207', '12'), ('T207-OLD', '2070009', 'Unrelated 207', '3')) x(issue, no, mark, page) ON x.issue = _t.issue_no;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000207f01', '00000000-0000-0000-0000-000000207a00', '{"en": "Mine 207"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000207e01', '00000000-0000-0000-0000-000000207f01', registry_id, '2070001', 'bulk_import', 'paid', '{"en": "Mine 207"}' FROM _t LIMIT 1;
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000207e01';
SELECT set_config('t207.mine', (SELECT id::text FROM watch.published_mark WHERE application_no = '2070001'), false);
SELECT set_config('t207.other', (SELECT id::text FROM watch.published_mark WHERE application_no = '2070009'), false);
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000207a00', true);
DO $$ DECLARE code text := ''; BEGIN
  ASSERT (SELECT items -> 0 ->> 'mark' = current_setting('t207.mine') FROM watch.fn_account_issues() WHERE issue_no = 'T207-MINE'), 'the item names its mark';
  ASSERT watch.fn_account_mark_page(current_setting('t207.mine')::uuid) IS NULL, 'not cut yet: nothing to show, the cutting is asked';
  BEGIN PERFORM watch.fn_account_mark_page(current_setting('t207.other')::uuid); EXCEPTION WHEN insufficient_privilege THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a mark that is not on the account''s list cannot be opened';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.mark_pages' AND payload ->> 'from_mark' = current_setting('t207.mine') AND payload ->> 'limit' = '1') = 1, 'one cutting job for that mark';
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.mark_pages' AND payload ->> 'from_mark' = current_setting('t207.other')) = 0, 'none for the other';
END $$;
UPDATE watch.published_mark SET extraction = extraction || '{"page_key": "AE/pages/T207/2070001.pdf"}' WHERE application_no = '2070001';
SET LOCAL ROLE meesam_app;
DO $$ BEGIN
  ASSERT watch.fn_account_mark_page(current_setting('t207.mine')::uuid) = 'AE/pages/T207/2070001.pdf', 'once cut, the page is given';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000207b00', true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_account_mark_page(current_setting('t207.mine')::uuid); EXCEPTION WHEN insufficient_privilege THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'another account cannot open it';
END $$;
ROLLBACK;
\echo ALL 0207 TESTS PASSED
