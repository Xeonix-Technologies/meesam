-- Tests for migration 0208: a notice about the account's trademark carries the trademark's name and opens its cut page.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000208a00', 'owner_company', '{"en": "Owner 208"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000208b00', 'owner_company', '{"en": "Other Owner 208"}', 'AE', now(), 'staff', 'verified');
UPDATE watch.publication_source s SET shown_to_accounts = true, active = true FROM registry.registry g WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin';
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key)
             SELECT s.id, v.no, current_date - v.d, 'AE/national_bulletin/' || v.no || '.zip' FROM s, (VALUES ('T208-NOW', 5), ('T208-MINE', 200), ('T208-OLD', 300)) v(no, d) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT DISTINCT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (registry_id, publication_date, issue_id, application_no, mark_text, classes, applicant_name, verify_state, extraction)
  SELECT registry_id, published_on, issue_id, x.no, jsonb_build_object('en', x.mark), '{35}', 'Holder 208 LLC', 'waived'::watch.verify_state, jsonb_build_object('file', 'accepted.pdf', 'page', x.page)
    FROM _t JOIN (VALUES ('T208-MINE', '2080001', 'Mine 208', '12'), ('T208-OLD', '2080009', 'Unrelated 208', '3')) x(issue, no, mark, page) ON x.issue = _t.issue_no;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000208f01', '00000000-0000-0000-0000-000000208a00', '{"en": "Mine 208"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000208e01', '00000000-0000-0000-0000-000000208f01', registry_id, '2080001', 'bulk_import', 'paid', '{"en": "Mine 208"}' FROM _t LIMIT 1;
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000208e01';
CREATE TEMP TABLE _n AS
  WITH n AS (INSERT INTO watch.published_notice (issue_id, registry_id, publication_date, part, application_no, fields, source)
             SELECT issue_id, registry_id, published_on, 'registration', '2080001', '{}'::jsonb, '{"file": "registrations.pdf", "page": "27"}'::jsonb FROM _t WHERE issue_no = 'T208-OLD' RETURNING id, registry_id, publication_date)
  SELECT * FROM n;
GRANT SELECT ON _n TO PUBLIC;
INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, notice_id)
  SELECT '00000000-0000-0000-0000-000000208e01', '00000000-0000-0000-0000-000000208a00', registry_id, publication_date, 'registration', '2080001', id FROM _n
  ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO UPDATE SET notice_id = EXCLUDED.notice_id;   -- the notice's own trigger may already have linked it
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000208a00', true);
DO $$ DECLARE code text := ''; v jsonb; BEGIN
  SELECT items -> 0 INTO v FROM watch.fn_account_issues() WHERE issue_no = 'T208-OLD';
  ASSERT v ->> 'kind' = 'notice' AND v ->> 'notice' = (SELECT id::text FROM _n) AND v ->> 'en' = 'Mine 208' AND v ->> 'page' = '27', 'the notice is listed with the trademark''s name: ' || COALESCE(v::text, 'none');
  ASSERT watch.fn_account_notice_page((SELECT id FROM _n)) IS NULL, 'not cut yet';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.mark_pages' AND payload ->> 'notice' = (SELECT id::text FROM _n)) = 1, 'the cutting of the notice''s page is asked once';
  PERFORM watch.fn_notice_page_set((SELECT id FROM _n), 'AE/pages/T208/registrations-p27-27.pdf');
END $$;
SET LOCAL ROLE meesam_app;
DO $$ BEGIN
  ASSERT watch.fn_account_notice_page((SELECT id FROM _n)) = 'AE/pages/T208/registrations-p27-27.pdf', 'once cut, the page is given';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000208b00', true);
DO $$ DECLARE code text := ''; BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_account_issues() WHERE issue_no = 'T208-OLD'), 'another account does not see that issue';
  BEGIN PERFORM watch.fn_account_notice_page((SELECT id FROM _n)); EXCEPTION WHEN insufficient_privilege THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'and cannot open the notice''s page';
END $$;
ROLLBACK;
\echo ALL 0208 TESTS PASSED
