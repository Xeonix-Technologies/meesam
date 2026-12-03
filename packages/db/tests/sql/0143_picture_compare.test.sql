-- Tests for migration 0143: a trademark's own picture gets its vectors; published pictures are compared with the
-- pictures of the watched trademarks; a picture match is an alert of its band, beside the words' own match.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE p jsonb; BEGIN
  SELECT rules -> 'picture' INTO p FROM watch.engine_config ORDER BY version DESC LIMIT 1;
  ASSERT p ->> 'on' = 'true' AND (p #>> '{both,medium,siglip}')::numeric > 0.5 AND (p #>> '{siglip_alone,very_high}')::numeric > (p #>> '{both,very_high,siglip}')::numeric,
    'the levels are configuration, and one model alone must be surer than two that agree';
  ASSERT (SELECT rules ->> 'past_from_band' FROM watch.engine_config ORDER BY version DESC LIMIT 1) = 'very_high', 'the earlier settings are carried into the new version';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000143a00', 'owner_company', '{"en": "Owner 143"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000143b00', 'owner_company', '{"en": "Other 143"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES ('00000000-0000-0000-0000-000000143a01', '00000000-0000-0000-0000-000000143a00', 'own@x143.test', 'Own', 'company_admin', 'active');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000143f01', '00000000-0000-0000-0000-000000143a00', '{"en": "zebrafox"}', 'word'),
  ('00000000-0000-0000-0000-000000143f02', '00000000-0000-0000-0000-000000143a00', '{"en": "sleeping"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text)
  SELECT v.id::uuid, v.fam::uuid, g.id, v.no, 'bulk_import', 'paid', jsonb_build_object('en', v.name)
    FROM registry.registry g, (VALUES ('00000000-0000-0000-0000-000000143e01', '00000000-0000-0000-0000-000000143f01', 'OWN143-1', 'zebrafox'),
                                      ('00000000-0000-0000-0000-000000143e02', '00000000-0000-0000-0000-000000143f02', 'OWN143-2', 'sleeping')) v(id, fam, no, name) WHERE g.code = 'AE';
INSERT INTO core.record_registry_scope (record_id, registry_id, kind) SELECT r.id, r.registry_id, 'filed' FROM core.record r WHERE r.id IN ('00000000-0000-0000-0000-000000143e01', '00000000-0000-0000-0000-000000143e02')
  ON CONFLICT DO NOTHING;
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000143e01';   -- the second one is not active: not watched
INSERT INTO core.document (id, record_id, doc_type, object_key, file_name, content_type, sha256) VALUES
  ('00000000-0000-0000-0000-000000143d01', '00000000-0000-0000-0000-000000143e01', 'IMG', 'own143_1_IMG.png', 'a.png', 'image/png', '\x01'),
  ('00000000-0000-0000-0000-000000143d02', '00000000-0000-0000-0000-000000143e02', 'IMG', 'own143_2_IMG.png', 'b.png', 'image/png', '\x02');
DELETE FROM platform.job WHERE kind = 'core.record_embed';
UPDATE core.record SET mark_image_doc_id = '00000000-0000-0000-0000-000000143d01' WHERE id = '00000000-0000-0000-0000-000000143e01';
UPDATE core.record SET mark_image_doc_id = '00000000-0000-0000-0000-000000143d02' WHERE id = '00000000-0000-0000-0000-000000143e02';
UPDATE core.record SET updated_at = now() WHERE id = '00000000-0000-0000-0000-000000143e01';
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'core.record_embed' AND payload ->> 'record_id' IN ('00000000-0000-0000-0000-000000143e01', '00000000-0000-0000-0000-000000143e02')) = 2,
    'a picture given to a trademark is queued for its vectors, once';
END $$;

CREATE TEMP TABLE _t AS
  WITH s AS (SELECT s.id, s.registry_id FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id WHERE g.code = 'AE' AND s.stream = 'national_bulletin'),
       i AS (INSERT INTO watch.publication_issue (source_id, issue_no, published_on, object_key, container, past)
             SELECT s.id, v.no, current_date - v.d, 'AE/national_bulletin/' || v.no || '.zip', 'zip', v.past FROM s, (VALUES ('T143-NOW', 5, false), ('T143-PAST', 90, true)) v(no, d, past) RETURNING id, issue_no, published_on)
  SELECT i.id AS issue_id, i.issue_no, i.published_on, s.registry_id FROM i, s;
GRANT SELECT ON _t TO PUBLIC;
INSERT INTO watch.reuse_register (registry_id, may_store, may_show, may_derive) SELECT DISTINCT registry_id, true, true, true FROM _t
  ON CONFLICT (registry_id) DO UPDATE SET may_store = true, may_show = true, may_derive = true;
-- a vector of 768 numbers whose likeness to (1, 0, 0, …) is s
CREATE FUNCTION pg_temp.v(s float8) RETURNS text LANGUAGE sql AS
  $$ SELECT '[' || s::text || ',' || sqrt(1 - s * s)::text || ',' || (SELECT string_agg('0', ',') FROM generate_series(1, 766)) || ']' $$;
CREATE TEMP TABLE _m (issue text, no text, name text, applicant text, s float8, se text, d float8, hash text, state text);
GRANT SELECT ON _m TO PUBLIC;
INSERT INTO _m VALUES
  ('T143-NOW', 'SAME',   'unrelated one',   'Somebody Else LLC', 0.50, 'S@1',   0.50, 'aaaaaaaaaaaaaaaa', 'waived'),   -- the very same picture file
  ('T143-NOW', 'BOTHVH', 'unrelated two',   'Somebody Else LLC', 0.96, 'S@1',   0.90, 'bbbbbbbbbbbbbbb1', 'waived'),   -- both models: Very high
  ('T143-NOW', 'BOTHH',  'unrelated three', 'Somebody Else LLC', 0.93, 'S@1',   0.82, 'bbbbbbbbbbbbbbb2', 'waived'),   -- both models: High
  ('T143-NOW', 'SPLIT',  'unrelated four',  'Somebody Else LLC', 0.96, 'S@1',   0.50, 'bbbbbbbbbbbbbbb3', 'waived'),   -- the models disagree: nothing
  ('T143-NOW', 'SONLY',  'unrelated five',  'Somebody Else LLC', 0.955, 'S@1',  NULL, 'bbbbbbbbbbbbbbb4', 'waived'),   -- one model alone: High
  ('T143-NOW', 'SLOW',   'unrelated six',   'Somebody Else LLC', 0.94, 'S@1',   NULL, 'bbbbbbbbbbbbbbb5', 'waived'),   -- one model alone at a level two would need: Medium
  ('T143-NOW', 'OLDENG', 'unrelated seven', 'Somebody Else LLC', 0.999, 'S@OLD', NULL, 'bbbbbbbbbbbbbbb6', 'waived'),  -- a vector of another engine is not compared
  ('T143-NOW', 'WORDS',  'zebrafox',        'Somebody Else LLC', 0.91, 'S@1',   0.75, 'bbbbbbbbbbbbbbb7', 'waived'),   -- the same word, and a Medium picture
  ('T143-NOW', 'LIFT',   'zebrafox marine', 'Somebody Else LLC', 0.96, 'S@1',   0.90, 'bbbbbbbbbbbbbbb8', 'waived'),   -- a weaker word match, and a Very high picture
  ('T143-NOW', 'OWN',    'unrelated eight', 'Owner 143',         0.96, 'S@1',   0.90, 'bbbbbbbbbbbbbbb9', 'waived'),   -- the owner's own application
  ('T143-NOW', 'UNREAD', 'unrelated nine',  'Somebody Else LLC', 0.99, 'S@1',   0.99, 'bbbbbbbbbbbbbbba', 'ai_extracted'), -- not accepted yet
  ('T143-PAST', 'PHIGH', 'unrelated ten',   'Somebody Else LLC', 0.93, 'S@1',   0.82, 'bbbbbbbbbbbbbbbb', 'waived'),   -- a past issue: High is not kept
  ('T143-PAST', 'PVH',   'unrelated eleven','Somebody Else LLC', 0.96, 'S@1',   0.90, 'bbbbbbbbbbbbbbbc', 'waived');   -- a past issue: Very high is an alert, not e-mailed
INSERT INTO watch.published_mark (issue_id, registry_id, publication_date, application_no, mark_text, classes, applicant_name, extraction)
  SELECT t.issue_id, t.registry_id, t.published_on, m.no, jsonb_build_object('en', m.name), '{5}', m.applicant, jsonb_build_object('page', '3', 'read_by', 'labels', 'image_key', 'AE/national_bulletin/' || m.issue || '.marks/' || m.no || '.png')
    FROM _m m JOIN _t t ON t.issue_no = m.issue;
UPDATE watch.published_mark pm SET verify_state = m.state::watch.verify_state FROM _m m JOIN _t t ON t.issue_no = m.issue WHERE pm.issue_id = t.issue_id AND pm.application_no = m.no;

SET LOCAL ROLE meesam_worker;
DO $$ DECLARE x record; r record; n int; BEGIN
  SELECT count(*) INTO n FROM core.fn_record_images_pending(true, 100) p WHERE p.record_id IN ('00000000-0000-0000-0000-000000143e01', '00000000-0000-0000-0000-000000143e02') AND p.need_siglip AND p.need_dino;
  ASSERT n = 2, 'both pictures wait for their vectors: ' || n;
  SELECT * INTO r FROM core.fn_record_images_pending(false, 100, '00000000-0000-0000-0000-000000143e01');
  ASSERT r.object_key = 'own143_1_IMG.png' AND r.need_siglip AND NOT r.need_dino, 'one trademark, and only the models the service has';
  ASSERT watch.fn_compare_pictures((SELECT issue_id FROM _t WHERE issue_no = 'T143-NOW'), NULL) = 0, 'nothing is compared before the vectors are in';
  FOR x IN SELECT pm.id, pm.issue_id, m.* FROM _m m JOIN _t t ON t.issue_no = m.issue JOIN watch.published_mark pm ON pm.issue_id = t.issue_id AND pm.application_no = m.no LOOP
    PERFORM watch.fn_mark_embedding_set(x.issue_id, x.id, 'siglip2', pg_temp.v(x.s), x.se, x.hash);
    IF x.d IS NOT NULL THEN PERFORM watch.fn_mark_embedding_set(x.issue_id, x.id, 'dinov3', pg_temp.v(x.d), 'D@1', x.hash); END IF;
  END LOOP;
  ASSERT core.fn_record_image_set('00000000-0000-0000-0000-000000143d01', 'siglip2', pg_temp.v(1), 'S@1', 'aaaaaaaaaaaaaaaa') = '00000000-0000-0000-0000-000000143e01', 'the vector is kept beside the trademark';
  PERFORM core.fn_record_image_set('00000000-0000-0000-0000-000000143d01', 'dinov3', pg_temp.v(1), 'D@1', 'aaaaaaaaaaaaaaaa');
  PERFORM core.fn_record_image_set('00000000-0000-0000-0000-000000143d02', 'siglip2', pg_temp.v(1), 'S@1', 'aaaaaaaaaaaaaaaa');
  ASSERT (SELECT count(*) FROM core.fn_record_images_pending(true, 100) p WHERE p.record_id = '00000000-0000-0000-0000-000000143e01') = 0, 'done';
  BEGIN PERFORM core.fn_record_image_set('00000000-0000-0000-0000-000000143d01', 'other', pg_temp.v(1), 'X', NULL); ASSERT false, 'only the two models';
  EXCEPTION WHEN invalid_parameter_value THEN NULL; END;
  -- a file that cannot be opened is noted and not asked again
  PERFORM core.fn_record_image_failed('00000000-0000-0000-0000-000000143d02', 'cannot identify image file');
  ASSERT (SELECT count(*) FROM core.fn_record_images_pending(true, 100) p WHERE p.record_id = '00000000-0000-0000-0000-000000143e02') = 0, 'not asked again';
  -- the whole issue: the words, then the pictures
  PERFORM watch.fn_compare_issue(t.issue_id) FROM _t t;
END $$;
RESET ROLE;

CREATE TEMP VIEW _a AS
  SELECT pm.application_no AS no, a.id AS alert_id, a.account_id, a.risk_band::text AS band, a.mailed_at, c.id AS cand, c.picture, c.score_image, c.score, c.explanation
    FROM watch.candidate c JOIN watch.published_mark pm ON pm.id = c.published_mark_id LEFT JOIN watch.alert a ON a.candidate_id = c.id
   WHERE c.record_id IN ('00000000-0000-0000-0000-000000143e01', '00000000-0000-0000-0000-000000143e02');
DO $$ DECLARE x record; n int; BEGIN
  ASSERT NOT EXISTS (SELECT 1 FROM _a WHERE cand IS NOT NULL AND (SELECT count(*) FROM watch.candidate c WHERE c.record_id = '00000000-0000-0000-0000-000000143e02') > 0), 'a trademark that is not watched is not compared';
  SELECT * INTO x FROM _a WHERE no = 'SAME';
  ASSERT x.band = 'very_high' AND x.picture ->> 'same' = 'true' AND x.explanation ->> 'by' = 'picture' AND x.score_image = 1, 'the very same picture is Very high whatever the words: ' || COALESCE(x.band, '-');
  ASSERT x.account_id = '00000000-0000-0000-0000-000000143a00' AND x.mailed_at IS NULL, 'an alert of the holder''s account, to be e-mailed';
  ASSERT (SELECT count(*) FROM platform.notification n WHERE n.kind = 'alert_new' AND n.payload ->> 'alert_id' = x.alert_id::text AND n.payload ->> 'by' = 'picture') = 1, 'and announced once';
  SELECT * INTO x FROM _a WHERE no = 'BOTHVH';
  ASSERT x.band = 'very_high' AND (x.picture ->> 'siglip')::numeric BETWEEN 0.959 AND 0.961 AND (x.picture ->> 'dino')::numeric BETWEEN 0.899 AND 0.901, 'both models agree: Very high: ' || COALESCE(x.picture::text, '-');
  ASSERT (SELECT band FROM _a WHERE no = 'BOTHH') = 'high', 'both models: High';
  ASSERT NOT EXISTS (SELECT 1 FROM _a WHERE no = 'SPLIT'), 'where the two models disagree nothing is kept';
  ASSERT (SELECT band FROM _a WHERE no = 'SONLY') = 'high', 'one model alone, at its own stricter level: High';
  ASSERT (SELECT band FROM _a WHERE no = 'SLOW') = 'medium', 'one model alone: Medium';
  ASSERT NOT EXISTS (SELECT 1 FROM _a WHERE no = 'OLDENG'), 'a vector made by another engine is not compared';
  SELECT * INTO x FROM _a WHERE no = 'WORDS';
  ASSERT x.band = 'very_high' AND x.picture ->> 'band' = 'medium' AND x.explanation ->> 'by' IS NULL AND jsonb_array_length(x.explanation -> 'reasons') > 0, 'the words'' alert keeps its band and its reasons; the picture is noted beside them: ' || COALESCE(x.band, '-');
  SELECT * INTO x FROM _a WHERE no = 'LIFT';
  ASSERT x.band = 'very_high' AND x.explanation ->> 'band' <> 'very_high' AND x.picture ->> 'band' = 'very_high', 'a stronger picture lifts the band of the words'' alert: ' || COALESCE(x.band, '-') || ' ' || COALESCE(x.explanation ->> 'band', '-');
  ASSERT (SELECT count(*) FROM _a WHERE no = 'LIFT') = 1, 'still one alert';
  SELECT * INTO x FROM _a WHERE no = 'OWN';
  ASSERT x.cand IS NOT NULL AND x.alert_id IS NULL AND x.picture ->> 'own' = 'true', 'the owner''s own application raises no alert';
  ASSERT NOT EXISTS (SELECT 1 FROM _a WHERE no = 'UNREAD'), 'a mark not accepted yet is not compared';
  ASSERT NOT EXISTS (SELECT 1 FROM _a WHERE no = 'PHIGH'), 'a past issue keeps nothing below the band its setting names';
  SELECT * INTO x FROM _a WHERE no = 'PVH';
  ASSERT x.band = 'very_high' AND x.mailed_at IS NOT NULL, 'a past issue: Very high is an alert, and is not e-mailed';
  -- again: nothing new, nothing twice
  SELECT count(*) INTO n FROM watch.alert WHERE record_id = '00000000-0000-0000-0000-000000143e01';
  ASSERT watch.fn_compare_pictures((SELECT issue_id FROM _t WHERE issue_no = 'T143-NOW'), NULL) = 0 AND watch.fn_compare_pictures(NULL, '00000000-0000-0000-0000-000000143e01') = 0, 'comparing again raises nothing new';
  ASSERT (SELECT count(*) FROM watch.alert WHERE record_id = '00000000-0000-0000-0000-000000143e01') = n AND n = 8, 'eight alerts: ' || n;
  -- the words compared again do not lose the picture; an alert the picture raised is not withdrawn as a Low match
  PERFORM watch.fn_compare(pm.registry_id, pm.publication_date, pm.id) FROM watch.published_mark pm JOIN _t t ON t.issue_id = pm.issue_id WHERE pm.application_no = 'WORDS';
  ASSERT (SELECT picture ->> 'band' FROM _a WHERE no = 'WORDS') = 'medium', 'kept';
  UPDATE watch.candidate c SET explanation = c.explanation || '{"band": "low"}' WHERE c.id = (SELECT cand FROM _a WHERE no = 'BOTHH');
  PERFORM watch.fn_alerts_settle();
  ASSERT (SELECT band FROM _a WHERE no = 'BOTHH') = 'high', 'the picture''s alert stays';
END $$;
-- the e-mail says which matches the pictures made
DO $$ DECLARE x record; i jsonb; BEGIN
  SELECT * INTO x FROM watch.fn_alert_mails_take() WHERE email = 'own@x143.test' AND kind = 'new';
  ASSERT x.alerts = 7, 'seven alerts in one e-mail, the past one left out: ' || COALESCE(x.alerts, 0);
  SELECT e INTO i FROM jsonb_array_elements(x.items) e WHERE e ->> 'mark' = 'unrelated one';
  ASSERT i ->> 'picture' = 'very_high' AND i ->> 'words' = 'false', 'found by the picture alone: ' || COALESCE(i::text, '-');
  SELECT e INTO i FROM jsonb_array_elements(x.items) e WHERE e ->> 'mark' = 'zebrafox';
  ASSERT i ->> 'picture' = 'medium' AND i ->> 'words' = 'true', 'found by the words, the pictures alike too: ' || COALESCE(i::text, '-');
END $$;
-- the levels switched off: nothing is compared
DO $$ BEGIN
  INSERT INTO watch.engine_config (version, engine, rules) SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1], jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{picture,on}', 'false') FROM watch.engine_config;
  DELETE FROM watch.alert WHERE candidate_id = (SELECT cand FROM _a WHERE no = 'SONLY');
  ASSERT watch.fn_compare_pictures((SELECT issue_id FROM _t WHERE issue_no = 'T143-NOW'), NULL) = 0 AND (SELECT alert_id FROM _a WHERE no = 'SONLY') IS NULL, 'off is off';
END $$;
-- the two pictures of an alert: for its own account only
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000143a00', true);
DO $$ DECLARE x record; BEGIN
  SELECT p.* INTO x FROM watch.fn_alert_pictures((SELECT a.id FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id WHERE pm.application_no = 'SAME')) p;
  ASSERT x.published_key = 'AE/national_bulletin/T143-NOW.marks/SAME.png' AND x.own_key = 'own143_1_IMG.png', 'the account sees the two pictures of its alert: ' || COALESCE(x.published_key, '-');
  BEGIN PERFORM watch.fn_compare_pictures(NULL, '00000000-0000-0000-0000-000000143e01'); ASSERT false, 'an account does not run the comparison';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN PERFORM core.fn_record_image_set('00000000-0000-0000-0000-000000143d01', 'siglip2', '[1]', 'X', NULL); ASSERT false, 'an account does not write vectors';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END $$;
RESET ROLE;
CREATE TEMP TABLE _one AS SELECT a.id FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id WHERE pm.application_no = 'SAME';
GRANT SELECT ON _one TO PUBLIC;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000143b00', true);
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_alert_pictures((SELECT id FROM _one))) = 0, 'another account gets nothing';
END $$;
RESET ROLE;
-- where the register does not allow showing, the published picture is not given
UPDATE watch.reuse_register SET may_show = false WHERE registry_id = (SELECT registry_id FROM _t LIMIT 1);
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000143a00', true);
DO $$ BEGIN
  ASSERT (SELECT published_key FROM watch.fn_alert_pictures((SELECT id FROM _one))) IS NULL, 'not shown against the re-use register';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0143 TESTS PASSED
