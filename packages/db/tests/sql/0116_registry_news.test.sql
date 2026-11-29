-- Tests for migration 0116: a bulletin's notice is linked to the watched record with its number, and its holders are told.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id, jsonb_array_elements(s.fetch_spec #> '{read,forms}') f
           WHERE g.code = 'AE' AND f ->> 'key' = 'cancellation') = 1, 'cancellations are a part the UAE source knows (0088)';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000116a00', 'owner_company', '{"en": "Owner 116"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000116b00', 'owner_company', '{"en": "Other 116"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000116a01', '00000000-0000-0000-0000-000000116a00', 'own@x116.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000116f01', '00000000-0000-0000-0000-000000116a00', '{"en": "Watched"}', 'word'),
  ('00000000-0000-0000-0000-000000116f02', '00000000-0000-0000-0000-000000116a00', '{"en": "Not active"}', 'word'),
  ('00000000-0000-0000-0000-000000116f03', '00000000-0000-0000-0000-000000116a00', '{"en": "By registration no"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, registration_no, entry_mode, paid_state, mark_text)
  SELECT v.id::uuid, v.fam::uuid, g.id, v.app, v.reg, 'bulk_import', 'paid', jsonb_build_object('en', v.name)
    FROM registry.registry g, (VALUES ('00000000-0000-0000-0000-000000116e01', '00000000-0000-0000-0000-000000116f01', 'N116-1', NULL, 'Watched'),
                                      ('00000000-0000-0000-0000-000000116e02', '00000000-0000-0000-0000-000000116f02', 'N116-2', NULL, 'Not active'),
                                      ('00000000-0000-0000-0000-000000116e03', '00000000-0000-0000-0000-000000116f03', 'A116-3', 'N116-3', 'By registration no')) v(id, fam, app, reg, name)
   WHERE g.code = 'AE';
UPDATE core.record SET activated_at = now() WHERE id IN ('00000000-0000-0000-0000-000000116e01', '00000000-0000-0000-0000-000000116e03');
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, container) SELECT id, 'T116', current_date - 400, 'AE/national_bulletin/T116_x.rar', 'rar' FROM s RETURNING id)
  SELECT i.id AS issue_id, s.registry_id FROM i, s;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
DELETE FROM platform.notification WHERE kind = 'registry_news';
-- a part is stored: an old issue, three numbers Meesam holds and one it does not
INSERT INTO watch.published_notice (issue_id, registry_id, publication_date, part, application_no, fields, source)
  SELECT t.issue_id, t.registry_id, current_date - 400, v.part, v.no, v.f::jsonb, '{"file": "t.pdf", "page": 7}'::jsonb
    FROM _t t, (VALUES ('transfer', 'N116-1', '{"new_owner": "New Owner Ltd"}'), ('cancellation', 'n116 2', '{"change": "not renewed"}'),
                       ('renewed', 'N116-3', '{}'), ('transfer', 'N116-9', '{}')) v(part, no, f);
DO $$ DECLARE m record; BEGIN
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000116e01' AND part = 'transfer' AND told AND mailed_at IS NULL) = 1, 'the watched record is linked to its notice, however old the issue';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000116e03' AND part = 'renewed') = 1, 'a notice is also found by the registration number';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000116e02') = 0, 'a mark that is not active is not watched: no link, nobody told';
  ASSERT (SELECT count(*) FROM platform.notification WHERE kind = 'registry_news' AND account_id = '00000000-0000-0000-0000-000000116a00') = 2, 'the holder is told once for each';
  ASSERT (SELECT count(*) FROM core.record WHERE id = '00000000-0000-0000-0000-000000116e01' AND mark_text = '{"en": "Watched"}'::jsonb) = 1, 'the notice does not write to the record';
  -- the mark is activated later: it is linked to what was already read, shown but not announced
  UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000116e02';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000116e02' AND part = 'cancellation' AND NOT told AND mailed_at IS NOT NULL) = 1, 'linked at activation, not announced';
  ASSERT (SELECT count(*) FROM platform.notification WHERE kind = 'registry_news' AND account_id = '00000000-0000-0000-0000-000000116a00') = 2, 'no new notice for old news';
  -- the part is read again: no second link, no second telling
  DELETE FROM watch.published_notice WHERE part = 'transfer' AND issue_id = (SELECT issue_id FROM _t);
  ASSERT (SELECT notice_id IS NULL FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000116e01'), 'the link outlives the rows of a reading';
  INSERT INTO watch.published_notice (issue_id, registry_id, publication_date, part, application_no, fields, source)
    SELECT issue_id, registry_id, current_date - 400, 'transfer', 'N116-1', '{"new_owner": "New Owner Ltd"}'::jsonb, '{"file": "t.pdf", "page": 7}'::jsonb FROM _t;
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000116e01') = 1 AND (SELECT notice_id IS NOT NULL FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000116e01'), 'read again: the same link, tied to the new row';
  ASSERT (SELECT count(*) FROM platform.notification WHERE kind = 'registry_news' AND account_id = '00000000-0000-0000-0000-000000116a00') = 2, 'and nobody is told twice';
  -- the e-mails: once
  SELECT * INTO m FROM watch.fn_news_mails_take() WHERE email = 'own@x116.test';
  ASSERT m.news = 2 AND jsonb_array_length(m.items) = 2 AND m.items @> '[{"part": "transfer", "mark": "Watched", "registry": "AE"}]'::jsonb, 'one e-mail with both pieces of news';
  ASSERT (SELECT count(*) FROM watch.fn_news_mails_take() WHERE email = 'own@x116.test') = 0, 'not sent a second time';
END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000116a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000116a01', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM core.fn_record_news('00000000-0000-0000-0000-000000116e01') WHERE part = 'transfer' AND fields ->> 'new_owner' = 'New Owner Ltd' AND file = 't.pdf' AND page = 7 AND issue_no = 'T116') = 1, 'the holder reads the notice with its source';
END $$;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000116b00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM core.fn_record_news('00000000-0000-0000-0000-000000116e01')) = 0, 'another account reads nothing of it';
END $$;
RESET ROLE;
UPDATE watch.reuse_register SET may_show = false WHERE registry_id = (SELECT registry_id FROM _t);
INSERT INTO watch.published_notice (issue_id, registry_id, publication_date, part, application_no, fields, source)
  SELECT issue_id, registry_id, current_date - 400, 'licence', 'N116-1', '{}'::jsonb, '{}'::jsonb FROM _t;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.record_news WHERE part = 'licence') = 0, 'nothing is linked where the registry''s data may not be shown';
END $$;
ROLLBACK;
\echo ALL 0116 TESTS PASSED
