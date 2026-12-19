-- Tests for migration 0149: likeness of meaning, read by the AI reader on the lead's request, one issue until the
-- Founder's word; compared as meaning against meaning and against the other mark's wording, strict (weight 0.75 at first; 0.70 since 0231, Founder ruling 19 Dec 2026).
BEGIN;
SET client_min_messages = warning;
-- since 0180 the settings in force let every issue be read; the gate itself is tested here with it closed again
INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1], jsonb_set(jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{logo_words,wider}', 'false'), '{meaning,wider}', 'false') FROM watch.engine_config;
DO $$ DECLARE p jsonb; BEGIN
  SELECT rules -> 'meaning' INTO p FROM watch.engine_config ORDER BY version DESC LIMIT 1;
  ASSERT p ->> 'on' = 'true' AND p ->> 'wider' = 'false' AND (p ->> 'weight')::numeric = 0.70, 'the settings are configuration';
  ASSERT (SELECT rules ? 'logo_words' AND rules ? 'weak_words' FROM watch.engine_config ORDER BY version DESC LIMIT 1), 'earlier settings carried';
END $$;
SELECT set_config('t149.lead', platform.fn_staff_invite('lead@x149.test', 'Lead 149', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x149.test';
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000149a00', 'owner_company', '{"en": "Owner 149"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES ('00000000-0000-0000-0000-000000149a01', '00000000-0000-0000-0000-000000149a00', 'own@x149.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000149f01', '00000000-0000-0000-0000-000000149a00', '{"en": "surya"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000149e01', '00000000-0000-0000-0000-000000149f01', g.id, 'OWN149-1', 'bulk_import', 'paid', '{"en": "Surya"}' FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.record_registry_scope (record_id, registry_id, kind) SELECT r.id, r.registry_id, 'filed' FROM core.record r WHERE r.id = '00000000-0000-0000-0000-000000149e01' ON CONFLICT DO NOTHING;
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000149e01';

CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, container)
             SELECT s.id, v.no, current_date - 3, 'AE/national_bulletin/' || v.no || '.zip', 'zip' FROM s, (VALUES ('T149-A'), ('T149-B')) v(no) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT DISTINCT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
INSERT INTO watch.published_mark (issue_id, registry_id, publication_date, application_no, mark_text, classes, applicant_name, extraction, verify_state)
  SELECT t.issue_id, t.registry_id, t.published_on, v.no, v.txt::jsonb, '{30}', v.app, '{"read_by": "labels"}', 'waived'
    FROM _t t JOIN (VALUES ('T149-A', 'BHASKAR', '{"en": "Bhaskar"}', 'Someone LLC'),   -- another word for sun
                           ('T149-A', 'SUN',     '{"en": "Sun"}', 'Someone LLC'),       -- the meaning of the trademark, as a word
                           ('T149-A', 'SHAMS',   '{"ar": "شمس"}', 'Someone LLC'),       -- sun in Arabic
                           ('T149-A', 'NOVAX',   '{"en": "Novaxir"}', 'Someone LLC'),   -- invented
                           ('T149-A', 'OWN',     '{"en": "Helios"}', 'Owner 149'),      -- the owner's own
                           ('T149-B', 'B1',      '{"en": "Sol"}', 'Someone LLC')) v(iss, no, txt, app) ON v.iss = t.issue_no;
DELETE FROM platform.job WHERE kind = 'watch.meaning_run';

SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t149.lead'), true);
DO $$ DECLARE v uuid; refused integer := 0; BEGIN
  v := watch.fn_meaning_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T149-A'), 'claude-haiku-5-5');
  PERFORM set_config('t149.run', v::text, false);
  ASSERT (SELECT items_total FROM watch.meaning_run WHERE id = v) = 6, 'five marks and the one watched trademark: ' || (SELECT items_total FROM watch.meaning_run WHERE id = v);
  BEGIN PERFORM watch.fn_meaning_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T149-B'), 'claude-haiku-5-5'); EXCEPTION WHEN object_in_use THEN refused := refused + 1; END;
  ASSERT refused = 1, 'another issue waits for the Founder''s word';
END $$;
RESET ROLE;

SET LOCAL ROLE meesam_worker;
DO $$ DECLARE run uuid := current_setting('t149.run')::uuid; x record; n integer := 0; BEGIN
  FOR x IN SELECT * FROM watch.fn_meaning_run_next(run, 40) LOOP
    n := n + 1;
    PERFORM watch.fn_meaning_set(run, x.kind, x.id, CASE COALESCE(x.wording ->> 'en', x.wording ->> 'ar')
      WHEN 'Surya' THEN '{"en": "sun", "ar": "شمس"}' WHEN 'Bhaskar' THEN '{"en": "sun", "ar": "شمس"}' WHEN 'Sun' THEN '{"en": "sun", "ar": "شمس"}'
      WHEN 'شمس' THEN '{"en": "sun", "ar": "شمس"}' WHEN 'Helios' THEN '{"en": "sun"}' ELSE '{}' END::jsonb);
  END LOOP;
  ASSERT n = 6, 'six to read: ' || n;
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_meaning_run_next(run, 40)), 'each read once';
  ASSERT (SELECT meaning FROM watch.record_meaning WHERE record_id = '00000000-0000-0000-0000-000000149e01') = '{"en": "sun", "ar": "شمس"}'::jsonb, 'the trademark''s meaning kept apart';
  ASSERT (SELECT NOT (extraction ? 'meaning') AND extraction ? 'meaning_read' FROM watch.published_mark WHERE application_no = 'NOVAX'), 'no meaning: read, none kept';
  PERFORM watch.fn_meaning_run_tokens(run, 3000, 500);
  ASSERT watch.fn_meaning_run_end(run, 'done', NULL) = 3, 'three alerts: ' || (SELECT alerts FROM watch.meaning_run WHERE id = run);
END $$;
RESET ROLE;

DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT pm.application_no AS no, a.risk_band::text AS band, c.meaning, c.explanation FROM watch.candidate c JOIN watch.published_mark pm ON pm.id = c.published_mark_id
             LEFT JOIN watch.alert a ON a.candidate_id = c.id WHERE c.record_id = '00000000-0000-0000-0000-000000149e01' AND c.meaning IS NOT NULL LOOP
    IF x.no IN ('BHASKAR', 'SUN', 'SHAMS') THEN
      ASSERT x.band = 'medium' AND (x.meaning ->> 'score')::numeric = 0.70, x.no || ': the same meaning reaches Medium and no more: ' || COALESCE(x.band, '-') || ' ' || x.meaning::text;
    ELSIF x.no = 'OWN' THEN ASSERT x.band IS NULL AND x.meaning ->> 'own' = 'true', 'the owner''s own: no alert';
    ELSE ASSERT false, 'unexpected match ' || x.no; END IF;
  END LOOP;
  ASSERT (SELECT meaning ->> 'how' FROM watch.candidate c JOIN watch.published_mark pm ON pm.id = c.published_mark_id WHERE pm.application_no = 'BHASKAR') = 'both', 'meaning against meaning';
  ASSERT (SELECT meaning #>> '{theirs,en}' FROM watch.candidate c JOIN watch.published_mark pm ON pm.id = c.published_mark_id WHERE pm.application_no = 'BHASKAR') = 'sun', 'the meaning shown';
  ASSERT (SELECT watch.fn_alert_mail_item(a.id) ->> 'meaning_text' FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id WHERE pm.application_no = 'BHASKAR') = 'sun', 'the e-mail names it';
  ASSERT watch.fn_compare_meanings((SELECT issue_id FROM _t WHERE issue_no = 'T149-A'), NULL) = 0, 'nothing twice';
  -- a changed wording is read again
  UPDATE core.record SET mark_text = '{"en": "Surya Gold"}' WHERE id = '00000000-0000-0000-0000-000000149e01';
  ASSERT EXISTS (SELECT 1 FROM watch.fn_meaning_items((SELECT issue_id FROM _t WHERE issue_no = 'T149-A'), 10) WHERE kind = 'record'), 'a changed wording is read again';
END $$;
ROLLBACK;
\echo ALL 0149 TESTS PASSED
