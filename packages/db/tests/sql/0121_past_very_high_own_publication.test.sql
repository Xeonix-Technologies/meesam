-- Tests for migration 0121: a past issue keeps Very high matches only; a holder is told when its own application is published.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT rules ->> 'past_from_band' = 'very_high' FROM watch.engine_config ORDER BY version DESC LIMIT 1), 'the band a past issue starts from is a setting';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000121a00', 'owner_company', '{"en": "Owner 121"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES ('00000000-0000-0000-0000-000000121a01', '00000000-0000-0000-0000-000000121a00', 'own@x121.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000121f01', '00000000-0000-0000-0000-000000121a00', '{"en": "quvento"}', 'word'),
  ('00000000-0000-0000-0000-000000121f02', '00000000-0000-0000-0000-000000121a00', '{"en": "later"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT v.id::uuid, v.fam::uuid, g.id, v.no, 'bulk_import', 'paid', jsonb_build_object('en', v.name)
    FROM registry.registry g, (VALUES ('00000000-0000-0000-0000-000000121e01', '00000000-0000-0000-0000-000000121f01', 'OWN121-1', 'quvento'),
                                      ('00000000-0000-0000-0000-000000121e02', '00000000-0000-0000-0000-000000121f02', 'OWN121-2', 'zzlater')) v(id, fam, no, name) WHERE g.code = 'AE';
INSERT INTO core.record_registry_scope (record_id, registry_id, kind) SELECT r.id, r.registry_id, 'filed' FROM core.record r WHERE r.id IN ('00000000-0000-0000-0000-000000121e01', '00000000-0000-0000-0000-000000121e02')
  ON CONFLICT DO NOTHING;
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000121e01';
CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, container, past)
             SELECT s.id, v.no, current_date - v.d, 'AE/national_bulletin/' || v.no || '.zip', 'zip', v.past FROM s, (VALUES ('T121-NOW', 5, false), ('T121-PAST', 90, true)) v(no, d, past) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT DISTINCT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
DELETE FROM platform.notification WHERE kind = 'registry_news';
-- (the others under another applicant's name: the same applicant and wording would be the holder's own, 0205)
-- what the two issues publish: the holder's own applications, the same word, and a first word shared
INSERT INTO watch.published_mark (issue_id, registry_id, publication_date, application_no, mark_text, classes, applicant_name, extraction)
  SELECT t.issue_id, t.registry_id, t.published_on, v.no, jsonb_build_object('en', v.name), '{5}', CASE WHEN v.no LIKE 'OWN%' THEN 'Somebody Else LLC' ELSE 'Another Applicant LLC' END, jsonb_build_object('part', v.part, 'page', '12', 'file', 'accepted.pdf')
    FROM _t t JOIN (VALUES ('T121-NOW', 'OWN121-1', 'quvento', 'accepted'), ('T121-NOW', 'N-1', 'quvento marine', 'accepted'),
                           ('T121-PAST', 'OWN121-1', 'quvento', 'madrid'), ('T121-PAST', 'OWN121-2', 'zzlater', 'accepted'),
                           ('T121-PAST', 'P-1', 'quvento', 'accepted'), ('T121-PAST', 'P-2', 'quvento marine', 'accepted')) v(issue, no, name, part) ON v.issue = t.issue_no;
UPDATE watch.published_mark m SET verify_state = 'waived' FROM _t t WHERE m.issue_id = t.issue_id;
DO $$ DECLARE m record; BEGIN
  FOR m IN SELECT x.registry_id, x.publication_date, x.id FROM watch.published_mark x JOIN _t t ON t.issue_id = x.issue_id LOOP PERFORM watch.fn_compare(m.registry_id, m.publication_date, m.id); END LOOP;
  -- the holder's own application
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000121e01' AND part = 'accepted' AND told AND mailed_at IS NULL AND mark_id IS NOT NULL) = 1, 'the holder is told that its application is published';
  ASSERT (SELECT count(*) FROM platform.notification WHERE kind = 'registry_news' AND account_id = '00000000-0000-0000-0000-000000121a00') = 1, 'once';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000121e01' AND part = 'madrid' AND NOT told AND mailed_at IS NOT NULL) = 1, 'from a past issue: shown, announced to nobody';
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000121e02') = 0, 'a mark that is not active has no news';
  ASSERT (SELECT count(*) FROM watch.fn_news_mails_take() WHERE email = 'own@x121.test' AND news = 1) = 1, 'one e-mail, for the current issue';
  -- matches
  ASSERT (SELECT count(*) FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id
           WHERE a.record_id = '00000000-0000-0000-0000-000000121e01' AND pm.application_no = 'N-1') = 1, 'a current issue alerts below Very high, as before';
  ASSERT (SELECT a.risk_band = 'very_high' AND a.mailed_at IS NOT NULL FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id
           WHERE a.record_id = '00000000-0000-0000-0000-000000121e01' AND pm.application_no = 'P-1'), 'a past issue: a Very high match is an alert, not e-mailed';
  ASSERT (SELECT count(*) FROM watch.candidate c JOIN watch.published_mark pm ON pm.id = c.published_mark_id WHERE pm.application_no = 'P-2') = 0, 'a past issue: a lower match is not kept at all';
END $$;
-- a record activated later: its earlier publication is shown, not announced
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000121e02';
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.record_news WHERE record_id = '00000000-0000-0000-0000-000000121e02' AND part = 'accepted' AND NOT told) = 1, 'linked when the record becomes watched';
END $$;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000121a00', true);
DO $$ DECLARE x record; BEGIN
  SELECT * INTO x FROM core.fn_record_news('00000000-0000-0000-0000-000000121e01') WHERE part = 'accepted';
  ASSERT x.issue_no = 'T121-NOW' AND x.fields ->> 'classes' = '5' AND x.fields ->> 'applicant' = 'Somebody Else LLC' AND x.page = 12 AND x.file = 'accepted.pdf', 'the publication is shown with its source: ' || x.fields::text;
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0121 TESTS PASSED
