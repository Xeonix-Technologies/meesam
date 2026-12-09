-- Tests for migration 0144: the words inside published pictures, read by the AI reader on the lead's request, one
-- issue until the Founder's word; what was read is kept beside the mark and compared as words for alerts.
BEGIN;
SET client_min_messages = warning;
-- since 0180 the settings in force let every issue be read; the gate itself is tested here with it closed again
INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1], jsonb_set(jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{logo_words,wider}', 'false'), '{meaning,wider}', 'false') FROM watch.engine_config;
DO $$ DECLARE p jsonb; BEGIN
  SELECT rules -> 'logo_words' INTO p FROM watch.engine_config ORDER BY version DESC LIMIT 1;
  ASSERT p ->> 'on' = 'true' AND p ->> 'wider' = 'false' AND (p ->> 'token_cap')::bigint > 0, 'the settings are configuration; further issues closed';
  ASSERT (SELECT rules -> 'picture' ->> 'on' FROM watch.engine_config ORDER BY version DESC LIMIT 1) = 'true', 'the earlier settings are carried into the new version';
END $$;
SELECT set_config('t144.lead', platform.fn_staff_invite('lead@x144.test', 'Lead 144', 'watch_lead')::text, false);
SELECT set_config('t144.rev', platform.fn_staff_invite('rev@x144.test', 'Rev 144', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x144.test', 'rev@x144.test');
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000144a00', 'owner_company', '{"en": "Owner 144"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES ('00000000-0000-0000-0000-000000144a01', '00000000-0000-0000-0000-000000144a00', 'own@x144.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000144f01', '00000000-0000-0000-0000-000000144a00', '{"en": "quokkavine"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000144e01', '00000000-0000-0000-0000-000000144f01', g.id, 'OWN144-1', 'bulk_import', 'paid', '{"en": "quokkavine"}' FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.record_registry_scope (record_id, registry_id, kind) SELECT r.id, r.registry_id, 'filed' FROM core.record r WHERE r.id = '00000000-0000-0000-0000-000000144e01' ON CONFLICT DO NOTHING;
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000144e01';

CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, container)
             SELECT s.id, v.no, current_date - 3, 'AE/national_bulletin/' || v.no || '.zip', 'zip' FROM s, (VALUES ('T144-A'), ('T144-B'), ('T144-C')) v(no) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT DISTINCT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
CREATE TEMP TABLE _m (issue text, no text, name text, applicant text, pic boolean, state text);
GRANT SELECT ON _m TO PUBLIC;
INSERT INTO _m VALUES
  ('T144-A', 'PICONLY', NULL,                'Somebody Else LLC', true,  'waived'),         -- a picture with no printed wording: its words match
  ('T144-A', 'LIFT',    'quokkavine harbour', 'Somebody Else LLC', true,  'waived'),         -- printed words a weaker match; the words in the picture lift it
  ('T144-A', 'OTHER',   'blue lantern',       'Somebody Else LLC', true,  'waived'),         -- the words in the picture are unrelated
  ('T144-A', 'OWNP',    NULL,                 'Owner 144',         true,  'waived'),         -- the owner's own application
  ('T144-A', 'NOPIC',   'quokka',             'Somebody Else LLC', false, 'waived'),         -- no picture: nothing to read
  ('T144-A', 'WAIT',    NULL,                 'Somebody Else LLC', true,  'ai_extracted'),   -- not accepted yet: not read
  ('T144-B', 'B1',      NULL,                 'Somebody Else LLC', true,  'waived'),
  ('T144-C', 'C1',      NULL,                 'Somebody Else LLC', false, 'waived');         -- an issue without pictures
INSERT INTO watch.published_mark (issue_id, registry_id, publication_date, application_no, mark_text, classes, applicant_name, extraction)
  SELECT t.issue_id, t.registry_id, t.published_on, m.no, CASE WHEN m.name IS NOT NULL THEN jsonb_build_object('en', m.name) END, '{5}', m.applicant,
         jsonb_build_object('page', '3', 'read_by', 'labels') || CASE WHEN m.pic THEN jsonb_build_object('image_key', 'AE/national_bulletin/' || m.issue || '.marks/' || m.no || '.png') ELSE '{}'::jsonb END
    FROM _m m JOIN _t t ON t.issue_no = m.issue;
UPDATE watch.published_mark pm SET verify_state = m.state::watch.verify_state FROM _m m JOIN _t t ON t.issue_no = m.issue WHERE pm.issue_id = t.issue_id AND pm.application_no = m.no;
-- the printed words first, as a reading of the issue does
SELECT watch.fn_compare_issue(issue_id) FROM _t WHERE issue_no = 'T144-A';
DELETE FROM platform.job WHERE kind = 'watch.logo_run';

-- who may start a run, and on which issue
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t144.rev'), true);
DO $$ DECLARE denied boolean := false; BEGIN
  BEGIN PERFORM watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-A'), 'claude-haiku-5-5'); EXCEPTION WHEN insufficient_privilege THEN denied := true; END;
  ASSERT denied, 'only the watch operations lead starts a reading';
END $$;
SELECT set_config('meesam.user_id', current_setting('t144.lead'), true);
DO $$ DECLARE v uuid; refused integer := 0; BEGIN
  BEGIN PERFORM watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-C'), 'claude-haiku-5-5'); EXCEPTION WHEN null_value_not_allowed THEN refused := refused + 1; END;
  BEGIN PERFORM watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-A'), ''); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  ASSERT refused = 2, 'an issue with no picture, or no model, is refused';
  v := watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-A'), 'claude-haiku-5-5');
  PERFORM set_config('t144.run', v::text, false);
  ASSERT (SELECT pictures_total FROM watch.logo_run WHERE id = v) = 4, 'the accepted marks with a picture: ' || (SELECT pictures_total FROM watch.logo_run WHERE id = v);
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.logo_run' AND payload ->> 'id' = v::text) = 1, 'queued for the worker';
  BEGIN PERFORM watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-A'), 'claude-haiku-5-5'); EXCEPTION WHEN unique_violation THEN refused := refused + 1; END;
  ASSERT refused = 3, 'one run at a time on an issue';
  -- Founder, 3 Dec 2026: one issue until he has seen its cost
  BEGIN PERFORM watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-B'), 'claude-haiku-5-5'); EXCEPTION WHEN object_in_use THEN refused := refused + 1; END;
  ASSERT refused = 4, 'another issue is refused while further issues are closed';
END $$;
RESET ROLE;

-- the worker reads: a few pictures at a time, the tokens counted, what was read kept beside the mark
SET LOCAL ROLE meesam_worker;
DO $$ DECLARE run uuid := current_setting('t144.run')::uuid; x record; n integer := 0; go boolean; BEGIN
  FOR x IN SELECT * FROM watch.fn_logo_run_next(run, 20) LOOP
    n := n + 1;
    PERFORM watch.fn_logo_words_set(run, x.mark_id, CASE (SELECT application_no FROM watch.published_mark WHERE id = x.mark_id)
      WHEN 'PICONLY' THEN '{"en": "QUOKKAVINE", "ar": null}' WHEN 'LIFT' THEN '{"en": "Quokkavine"}' WHEN 'OWNP' THEN '{"en": "quokkavine"}'
      ELSE '{"en": "Lantern", "fr": "lanterne"}' END::jsonb, NULL);
  END LOOP;
  ASSERT n = 4, 'four pictures to read: ' || n;
  ASSERT (SELECT status FROM watch.logo_run WHERE id = run) = 'reading' AND (SELECT started_at FROM watch.logo_run WHERE id = run) IS NOT NULL, 'the run is reading';
  go := watch.fn_logo_run_tokens(run, 9000, 400);
  ASSERT go, 'below its ceiling the run goes on';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.fn_logo_run_next(run, 20)), 'a picture is read once';
  ASSERT (SELECT extraction -> 'logo_words' FROM watch.published_mark WHERE application_no = 'OTHER') = '{"en": "Lantern"}'::jsonb, 'only the two scripts compared today are kept';
  ASSERT (SELECT mark_text FROM watch.published_mark WHERE application_no = 'PICONLY') IS NULL, 'the printed wording is never replaced';
  ASSERT watch.fn_logo_run_end(run, 'done', NULL) = 1, 'one new alert when the run ends (the other is lifted)';
END $$;
RESET ROLE;

CREATE TEMP VIEW _a AS
  SELECT pm.application_no AS no, a.id AS alert_id, a.risk_band::text AS band, c.id AS cand, c.logo, c.explanation
    FROM watch.candidate c JOIN watch.published_mark pm ON pm.id = c.published_mark_id LEFT JOIN watch.alert a ON a.candidate_id = c.id
   WHERE c.record_id = '00000000-0000-0000-0000-000000144e01';
DO $$ DECLARE x record; r watch.logo_run; BEGIN
  SELECT * INTO r FROM watch.logo_run WHERE id = current_setting('t144.run')::uuid;
  ASSERT r.status = 'done' AND r.pictures_read = 4 AND r.words_found = 4 AND r.requests = 1 AND r.input_tokens = 9000 AND r.output_tokens = 400 AND r.alerts = 1, 'the run''s counts: ' || row_to_json(r)::text;
  SELECT * INTO x FROM _a WHERE no = 'PICONLY';
  ASSERT x.band = 'very_high' AND x.explanation ->> 'by' = 'logo' AND x.logo ->> 'band' = 'very_high' AND x.logo #>> '{words,en}' = 'QUOKKAVINE', 'a picture''s words alone raise an alert of their band: ' || COALESCE(x.band, '-');
  ASSERT (SELECT count(*) FROM platform.notification n WHERE n.kind = 'alert_new' AND n.payload ->> 'alert_id' = x.alert_id::text AND n.payload ->> 'by' = 'logo') = 1, 'announced once';
  SELECT * INTO x FROM _a WHERE no = 'LIFT';
  ASSERT x.band = 'very_high' AND x.explanation ->> 'band' <> 'very_high' AND x.logo ->> 'band' = 'very_high', 'the words in the picture lift the band of the printed words'' alert: ' || COALESCE(x.band, '-') || ' ' || COALESCE(x.explanation ->> 'band', '-');
  ASSERT (SELECT count(*) FROM _a WHERE no = 'LIFT') = 1, 'still one alert';
  ASSERT NOT EXISTS (SELECT 1 FROM _a WHERE no = 'OTHER' AND alert_id IS NOT NULL), 'unrelated words raise nothing';
  SELECT * INTO x FROM _a WHERE no = 'OWNP';
  ASSERT x.cand IS NOT NULL AND x.alert_id IS NULL AND x.logo ->> 'own' = 'true', 'the owner''s own application raises no alert';
  ASSERT NOT EXISTS (SELECT 1 FROM _a WHERE no = 'WAIT'), 'a mark not accepted yet is not read or compared';
END $$;

-- comparing again raises nothing new; a trademark compared by itself finds the words in the pictures too
SET LOCAL ROLE meesam_worker;
DO $$ DECLARE n integer; BEGIN
  SELECT count(*) INTO n FROM watch.alert WHERE record_id = '00000000-0000-0000-0000-000000144e01';
  ASSERT watch.fn_compare_logo_words((SELECT issue_id FROM _t WHERE issue_no = 'T144-A'), NULL) = 0, 'nothing twice';
  ASSERT watch.fn_compare_logo_words(NULL, '00000000-0000-0000-0000-000000144e01') = 0, 'nothing twice by the trademark either';
  ASSERT (SELECT count(*) FROM watch.alert WHERE record_id = '00000000-0000-0000-0000-000000144e01') = n, 'same alerts';
END $$;
RESET ROLE;
-- the printed words compared again do not lose the words in the picture; their alert is not withdrawn as a Low match
DO $$ BEGIN
  PERFORM watch.fn_compare(pm.registry_id, pm.publication_date, pm.id) FROM watch.published_mark pm JOIN _t t ON t.issue_id = pm.issue_id WHERE pm.application_no = 'LIFT';
  ASSERT (SELECT logo ->> 'band' FROM _a WHERE no = 'LIFT') = 'very_high', 'kept';
  UPDATE watch.candidate c SET explanation = c.explanation || '{"band": "low"}' WHERE c.id = (SELECT cand FROM _a WHERE no = 'LIFT');
  PERFORM watch.fn_alerts_settle();
  ASSERT (SELECT band FROM _a WHERE no = 'LIFT') = 'very_high', 'the alert the words in the picture lifted stays';
END $$;
-- the e-mail says which matches the words inside the picture made
DO $$ DECLARE x record; i jsonb; BEGIN
  SELECT * INTO x FROM watch.fn_alert_mails_take() WHERE email = 'own@x144.test' AND kind = 'new';
  SELECT e INTO i FROM jsonb_array_elements(x.items) e WHERE e ->> 'mark' IS NULL;
  ASSERT i ->> 'logo' = 'very_high' AND i ->> 'logo_words' = 'QUOKKAVINE' AND i ->> 'words' = 'false', 'found by the words in the picture alone: ' || COALESCE(i::text, '-');
  SELECT e INTO i FROM jsonb_array_elements(x.items) e WHERE e ->> 'mark' = 'quokkavine harbour';
  ASSERT i ->> 'logo' = 'very_high' AND i ->> 'words' = 'true', 'found by the printed words, the words in the picture alike too: ' || COALESCE(i::text, '-');
END $$;

-- a run is stopped by the lead; the ceiling stops the worker; the Founder's word opens further issues
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t144.lead'), true);
DO $$ DECLARE v uuid; BEGIN
  v := watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-A'), 'claude-haiku-5-5', true);
  ASSERT (SELECT pictures_total FROM watch.logo_run WHERE id = v) = 2, 'the same issue may be read again; only the pictures printed without wording';
  PERFORM watch.fn_logo_run_stop(v);
  ASSERT (SELECT status FROM watch.logo_run WHERE id = v) = 'stopped', 'stopped by the lead';
END $$;
RESET ROLE;
DO $$ DECLARE v uuid; BEGIN
  INSERT INTO watch.logo_run (issue_id, model, token_cap, status) SELECT issue_id, 'claude-haiku-5-5', 1000, 'reading' FROM _t WHERE issue_no = 'T144-B' RETURNING id INTO v;
  ASSERT NOT watch.fn_logo_run_tokens(v, 900, 200), 'at its ceiling the run stops';
  DELETE FROM watch.logo_run WHERE id = v;
  INSERT INTO watch.engine_config (version, engine, rules)
    SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1], jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{logo_words,wider}', 'true') FROM watch.engine_config;
END $$;
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t144.lead'), true);
DO $$ BEGIN
  ASSERT watch.fn_logo_run_request((SELECT issue_id FROM _t WHERE issue_no = 'T144-B'), 'claude-haiku-5-5') IS NOT NULL, 'with the Founder''s word, another issue';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0144 TESTS PASSED
