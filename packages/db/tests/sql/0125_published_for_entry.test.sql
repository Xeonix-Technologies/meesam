-- Tests for migration 0125: what the registry published about one exact number, for a signed-in account, where showing is allowed.
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000125a00', 'owner_company', '{"en": "Owner 125"}', 'AE', now(), 'staff', 'verified');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key) SELECT s.id, v.no, current_date - v.d, 'AE/x/' || v.no FROM s, (VALUES ('T125-A', 60), ('T125-B', 20)) v(no, d) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show) SELECT DISTINCT registry_id, true, true FROM _t ON CONFLICT (registry_id) DO UPDATE SET may_show = true;
INSERT INTO watch.published_mark (issue_id, registry_id, publication_date, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT t.issue_id, t.registry_id, t.published_on, v.no, v.txt::jsonb, v.cls::smallint[], 'Applicant LLC', v.ex::jsonb, v.st::watch.verify_state
    FROM _t t JOIN (VALUES ('T125-A', '125/001', '{"en": "OLDER"}', '{5}', '{"page": "3"}', 'waived'),
                           ('T125-B', '125001', '{"en": "NEWER", "ar": "أحدث"}', '{5,30}', '{"page": "12", "goods": "Coffee; tea", "filing_date": "2026-03-04", "image_key": "AE/x/T125-B.marks/125001.png"}', 'waived'),
                           ('T125-B', '125002', '{"en": "WAITING"}', '{9}', '{}', 'ai_extracted')) v(issue, no, txt, cls, ex, st) ON v.issue = t.issue_no;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE x record; BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_published_for('AE', '125001')) = 0, 'nobody signed in: nothing';
  PERFORM set_config('meesam.account_id', '00000000-0000-0000-0000-000000125a00', true);
  SELECT * INTO x FROM watch.fn_published_for('ae', ' 125-001 ');
  ASSERT x.mark_text_en = 'NEWER' AND x.mark_text_ar = 'أحدث' AND x.classes = '{5,30}' AND x.issue_no = 'T125-B' AND x.goods = 'Coffee; tea' AND x.page = 12, 'the latest publication of that number, however the number is written: ' || COALESCE(x.mark_text_en, '-');
  ASSERT x.filing_date = DATE '2026-03-04' AND x.has_picture AND x.oppose_until IS NOT DISTINCT FROM watch.fn_opposition_deadline((SELECT registry_id FROM _t LIMIT 1), x.publication_date), 'with the filing date printed, the picture, and the last day to oppose by the registry''s rules (0126)';
  ASSERT (SELECT count(*) FROM watch.fn_published_for('AE', '125002')) = 0, 'a mark still waiting for verification is not proposed';
  ASSERT (SELECT count(*) FROM watch.fn_published_for('AE', '1250')) = 0, 'an exact number only: never part of one';
  ASSERT (SELECT count(*) FROM watch.fn_published_for('AE', '')) = 0, 'no number, nothing';
END $$;
RESET ROLE;
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000125f01', '00000000-0000-0000-0000-000000125a00', '{"en": "newer"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000125e01', '00000000-0000-0000-0000-000000125f01', registry_id, '125001', 'existing', 'paid', '{"en": "newer"}' FROM _t LIMIT 1;
SET LOCAL ROLE meesam_app;
DO $$ BEGIN
  PERFORM set_config('meesam.account_id', '00000000-0000-0000-0000-000000125a00', true);
  ASSERT watch.fn_published_picture('00000000-0000-0000-0000-000000125e01') = 'AE/x/T125-B.marks/125001.png', 'the holder is offered the bulletin''s picture of its own number';
  PERFORM set_config('meesam.account_id', '00000000-0000-0000-0000-00000012ffff', true);
  ASSERT watch.fn_published_picture('00000000-0000-0000-0000-000000125e01') IS NULL, 'another account is not';
END $$;
RESET ROLE;
UPDATE watch.reuse_register SET may_show = NULL WHERE registry_id = (SELECT registry_id FROM _t LIMIT 1);
SET LOCAL ROLE meesam_app;
DO $$ BEGIN
  PERFORM set_config('meesam.account_id', '00000000-0000-0000-0000-000000125a00', true);
  ASSERT (SELECT count(*) FROM watch.fn_published_for('AE', '125001')) = 0, 'not where the re-use register does not allow showing';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0125 TESTS PASSED
