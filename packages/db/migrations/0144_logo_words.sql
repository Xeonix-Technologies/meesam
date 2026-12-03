-- 0144: the words inside a published picture, read by the AI reader and compared as words (Founder, 3 Dec 2026:
-- "words inside a logo: yes, with the AI reader"; its cost is reported on one issue before it runs on any other, and
-- whole-issue AI readings are never started without his say).
--   1. watch.logo_run: one reading of the pictures of one issue, started by the watch operations lead in the
--      Operations Console (never by itself), with its size ceiling and its counts of requests and tokens;
--   2. the gate: while engine_config.rules.logo_words.wider is not true, runs are allowed on one issue only, the
--      first one read; another issue is refused until the Founder's word is recorded as a new engine_config version;
--   3. what was read is kept beside the published mark (extraction.logo_words, extraction.logo_read), never in place
--      of the wording the registry printed (rule 13);
--   4. watch.fn_compare_logo_words(issue, record): the words read against the wording of the watched trademarks of
--      the registry, by the words' own engine and bands; the match is kept beside the words' and the picture's own
--      (candidate.logo), raises an alert of its band or lifts the band of an alert already raised (never lowers it).
BEGIN;

-- the settings: configuration, a new version
INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         (array_agg(rules ORDER BY version DESC))[1] || '{"logo_words": {"on": true, "wider": false, "per_request": 8, "token_cap": 2000000, "max_pictures": 3000}}'::jsonb
    FROM watch.engine_config;

-- 1. a reading of the pictures of one issue
CREATE TABLE watch.logo_run (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  issue_id       uuid NOT NULL REFERENCES watch.publication_issue(id),
  model          text NOT NULL,
  only_unworded  boolean NOT NULL DEFAULT false,   -- only the pictures of marks printed without wording
  status         text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'reading', 'done', 'failed', 'stopped')),
  requested_by   uuid NULL REFERENCES core.app_user(id),
  pictures_total integer NOT NULL DEFAULT 0,
  pictures_read  integer NOT NULL DEFAULT 0,
  words_found    integer NOT NULL DEFAULT 0,       -- pictures in which some wording was read
  skipped        integer NOT NULL DEFAULT 0,       -- pictures not sent (too large, not found)
  requests       integer NOT NULL DEFAULT 0,
  input_tokens   bigint NOT NULL DEFAULT 0,
  output_tokens  bigint NOT NULL DEFAULT 0,
  token_cap      bigint NOT NULL CHECK (token_cap > 0),
  alerts         integer NULL,                     -- alerts the comparison raised when the run ended
  error          text NULL,
  started_at     timestamptz NULL,
  finished_at    timestamptz NULL,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON watch.logo_run (created_at DESC);
CREATE UNIQUE INDEX logo_run_one_active ON watch.logo_run (issue_id) WHERE status IN ('queued', 'reading');
ALTER TABLE watch.logo_run ENABLE ROW LEVEL SECURITY;
CREATE POLICY logo_run_read ON watch.logo_run FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.logo_run TO meesam_staff, meesam_admin, meesam_worker;

-- the pictures of an issue that may be read: accepted marks with a picture cut out of the bulletin
CREATE FUNCTION watch.fn_logo_pictures(p_issue_id uuid, p_only_unworded boolean) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  SELECT count(*)::int FROM watch.published_mark m
   WHERE m.issue_id = p_issue_id AND m.extraction ? 'image_key' AND m.verify_state <> 'ai_extracted'
     AND (NOT p_only_unworded OR m.mark_text_norm IS NULL OR m.mark_text_norm = '{}'::jsonb)
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_logo_pictures(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_logo_pictures(uuid, boolean) TO meesam_staff, meesam_admin, meesam_worker;

-- 2. a run is started by the watch operations lead; one issue only until the Founder's word widens it
CREATE FUNCTION watch.fn_logo_run_request(p_issue_id uuid, p_model text, p_only_unworded boolean DEFAULT false) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, core, public, pg_temp AS $$
DECLARE v_id uuid; v_model text := NULLIF(btrim(left(p_model, 80)), ''); cfg jsonb; v_reg uuid; v_n integer; v_first uuid;
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF v_model IS NULL OR v_model !~ '^[a-z0-9.-]+$' THEN RAISE EXCEPTION 'a model is required' USING ERRCODE = '22023'; END IF;
  SELECT c.rules -> 'logo_words' INTO cfg FROM watch.engine_config c WHERE c.effective_from <= current_date ORDER BY c.version DESC LIMIT 1;
  IF cfg IS NULL OR COALESCE(cfg ->> 'on', 'false') <> 'true' THEN RAISE EXCEPTION 'reading the words inside pictures is switched off' USING ERRCODE = '55000'; END IF;
  SELECT s.registry_id INTO v_reg FROM watch.publication_issue x JOIN watch.publication_source s ON s.id = x.source_id WHERE x.id = p_issue_id;
  IF v_reg IS NULL THEN RAISE EXCEPTION 'no such issue' USING ERRCODE = 'P0002'; END IF;
  IF EXISTS (SELECT 1 FROM watch.reuse_register r WHERE r.registry_id = v_reg AND (r.may_store IS FALSE OR r.may_derive IS FALSE)) THEN
    RAISE EXCEPTION 'the re-use register does not allow processing this registry''s publications' USING ERRCODE = '42501';
  END IF;
  -- Founder, 3 Dec 2026: the cost is reported on one issue before the reader runs on any other
  SELECT r.issue_id INTO v_first FROM watch.logo_run r WHERE r.status <> 'failed' OR r.pictures_read > 0 ORDER BY r.created_at LIMIT 1;
  IF v_first IS NOT NULL AND v_first <> p_issue_id AND COALESCE(cfg ->> 'wider', 'false') <> 'true' THEN
    RAISE EXCEPTION 'the words inside pictures are read on one issue until the Founder has seen its cost' USING ERRCODE = '55006';
  END IF;
  IF EXISTS (SELECT 1 FROM watch.logo_run r WHERE r.issue_id = p_issue_id AND r.status IN ('queued', 'reading')) THEN
    RAISE EXCEPTION 'the pictures of this issue are already being read' USING ERRCODE = '23505';
  END IF;
  v_n := watch.fn_logo_pictures(p_issue_id, COALESCE(p_only_unworded, false));
  IF v_n = 0 THEN RAISE EXCEPTION 'this issue has no accepted mark with a picture' USING ERRCODE = '22004'; END IF;
  IF v_n > COALESCE((cfg ->> 'max_pictures')::integer, 3000) THEN RAISE EXCEPTION 'too many pictures for one run' USING ERRCODE = '54000'; END IF;
  INSERT INTO watch.logo_run (issue_id, model, only_unworded, requested_by, pictures_total, token_cap)
  VALUES (p_issue_id, v_model, COALESCE(p_only_unworded, false), platform.current_user_id(), v_n, GREATEST(10000, COALESCE((cfg ->> 'token_cap')::bigint, 2000000)))
  RETURNING id INTO v_id;
  PERFORM platform.enqueue_job('watch.logo_run', jsonb_build_object('id', v_id, 'step', 0), now(), 'watch.logo_run:' || v_id || ':0');
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_logo_run_request(uuid, text, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_logo_run_request(uuid, text, boolean) TO meesam_staff, meesam_admin;

CREATE FUNCTION watch.fn_logo_run_stop(p_run_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE watch.logo_run SET status = 'stopped', error = COALESCE(error, 'stopped by the watch operations lead'), finished_at = now(), updated_at = now()
   WHERE id = p_run_id AND status IN ('queued', 'reading');
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_logo_run_stop(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_logo_run_stop(uuid) TO meesam_staff, meesam_admin;

-- the worker's side: the next pictures, what was read, the tokens, the end
CREATE FUNCTION watch.fn_logo_run_next(p_run_id uuid, p_limit integer)
RETURNS TABLE (mark_id uuid, image_key text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.logo_run;
BEGIN
  SELECT * INTO r FROM watch.logo_run WHERE id = p_run_id;
  IF r.id IS NULL OR r.status NOT IN ('queued', 'reading') THEN RETURN; END IF;
  IF r.status = 'queued' THEN UPDATE watch.logo_run SET status = 'reading', started_at = now(), updated_at = now() WHERE id = p_run_id; END IF;
  RETURN QUERY
    SELECT m.id, m.extraction ->> 'image_key' FROM watch.published_mark m
     WHERE m.issue_id = r.issue_id AND m.extraction ? 'image_key' AND m.verify_state <> 'ai_extracted' AND NOT (m.extraction ? 'logo_read')
       AND (NOT r.only_unworded OR m.mark_text_norm IS NULL OR m.mark_text_norm = '{}'::jsonb)
     ORDER BY (m.extraction ->> 'page') NULLS LAST, m.id LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 8), 20));
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_logo_run_next(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_logo_run_next(uuid, integer) TO meesam_worker;

-- what the reader found in one picture (p_words: {"en": …, "ar": …}; an empty object where it read none);
-- p_skipped: the picture was not sent (too large, not found) and is not asked again in this run's issue
CREATE FUNCTION watch.fn_logo_words_set(p_run_id uuid, p_mark_id uuid, p_words jsonb, p_skipped text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.logo_run; w jsonb := '{}'::jsonb; k text; v text; n integer;
BEGIN
  SELECT * INTO r FROM watch.logo_run WHERE id = p_run_id;
  IF r.id IS NULL THEN RAISE EXCEPTION 'no such run' USING ERRCODE = 'P0002'; END IF;
  -- only the two scripts compared today, each a short text; anything else the reader returned is left out
  FOR k, v IN SELECT key, value FROM jsonb_each_text(COALESCE(p_words, '{}'::jsonb)) LOOP
    IF k IN ('en', 'ar') AND v IS NOT NULL AND btrim(v) <> '' AND lower(btrim(v)) NOT IN ('null', 'none') THEN w := w || jsonb_build_object(k, left(btrim(v), 200)); END IF;
  END LOOP;
  UPDATE watch.published_mark m
     SET extraction = (m.extraction - 'logo_words') || jsonb_build_object('logo_read', jsonb_strip_nulls(jsonb_build_object('run', p_run_id, 'model', r.model, 'at', now(), 'skipped', p_skipped)))
                      || CASE WHEN w <> '{}'::jsonb AND p_skipped IS NULL THEN jsonb_build_object('logo_words', w) ELSE '{}'::jsonb END
   WHERE m.issue_id = r.issue_id AND m.id = p_mark_id AND NOT (m.extraction ? 'logo_read');
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RETURN; END IF;
  UPDATE watch.logo_run SET pictures_read = pictures_read + CASE WHEN p_skipped IS NULL THEN 1 ELSE 0 END,
         skipped = skipped + CASE WHEN p_skipped IS NULL THEN 0 ELSE 1 END,
         words_found = words_found + CASE WHEN w <> '{}'::jsonb AND p_skipped IS NULL THEN 1 ELSE 0 END, updated_at = now()
   WHERE id = p_run_id;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_logo_words_set(uuid, uuid, jsonb, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_logo_words_set(uuid, uuid, jsonb, text) TO meesam_worker;

-- one request's tokens; returns false once the run has reached its size ceiling (or was stopped)
CREATE FUNCTION watch.fn_logo_run_tokens(p_run_id uuid, p_in integer, p_out integer) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.logo_run;
BEGIN
  UPDATE watch.logo_run SET requests = requests + 1, input_tokens = input_tokens + GREATEST(0, COALESCE(p_in, 0)), output_tokens = output_tokens + GREATEST(0, COALESCE(p_out, 0)), updated_at = now()
   WHERE id = p_run_id RETURNING * INTO r;
  RETURN r.status = 'reading' AND r.input_tokens + r.output_tokens < r.token_cap;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_logo_run_tokens(uuid, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_logo_run_tokens(uuid, integer, integer) TO meesam_worker;

-- the end of a run: what was read is compared (also after a stop or the ceiling: what was paid for is used)
CREATE FUNCTION watch.fn_logo_run_end(p_run_id uuid, p_status text, p_error text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.logo_run; n integer;
BEGIN
  IF p_status NOT IN ('done', 'failed', 'stopped') THEN RAISE EXCEPTION 'not an end' USING ERRCODE = '22023'; END IF;
  SELECT * INTO r FROM watch.logo_run WHERE id = p_run_id;
  IF r.id IS NULL THEN RETURN 0; END IF;
  n := watch.fn_compare_logo_words(r.issue_id, NULL);
  UPDATE watch.logo_run SET status = CASE WHEN status = 'stopped' THEN status ELSE p_status END, error = COALESCE(error, left(p_error, 500)),
         alerts = COALESCE(alerts, 0) + n, finished_at = COALESCE(finished_at, now()), updated_at = now()
   WHERE id = p_run_id;
  RETURN n;
END $$;

-- 3./4. the comparison, beside the words' and the picture's own
ALTER TABLE watch.candidate ADD COLUMN logo jsonb NULL;

CREATE FUNCTION watch.fn_compare_logo_words(p_issue_id uuid, p_record_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE cfg watch.engine_config; w jsonb; th watch.threshold; x record; a record; t record; u watch.reuse_register;
        v_band watch.risk_band; v_old watch.risk_band; v_past_from numeric; v_run uuid; v_run_issue uuid; v_cand uuid; v_alert uuid;
        v_new integer := 0; v_days integer; v_overlap smallint[]; v_logo jsonb; v_deadline date; v_own boolean; v_norm jsonb;
BEGIN
  IF p_issue_id IS NULL AND p_record_id IS NULL THEN RETURN 0; END IF;
  SELECT * INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  w := cfg.rules;
  IF COALESCE(w #>> '{logo_words,on}', 'false') <> 'true' THEN RETURN 0; END IF;
  v_days := COALESCE((w ->> 'backfill_days')::integer, 365);
  FOR x IN
    SELECT m.id AS mark_id, m.registry_id, m.publication_date, m.issue_id, m.classes, m.applicant_name, m.extraction -> 'logo_words' AS words,
           COALESCE(i.past, false) AS past, rec.id AS record_id, rec.mark_text_norm AS rnorm, acc.name AS owner_name,
           COALESCE((SELECT array_agg(n.number ORDER BY n.number) FROM core.record_class rc JOIN registry.nice_class n ON n.id = rc.nice_class_id WHERE rc.record_id = rec.id), '{}') AS rclasses
      FROM watch.published_mark m
      LEFT JOIN watch.publication_issue i ON i.id = m.issue_id
      JOIN core.record_registry_scope sc ON sc.registry_id = m.registry_id
      JOIN core.record rec ON rec.id = sc.record_id
      JOIN core.mark_family f ON f.id = rec.mark_family_id
      LEFT JOIN core.account acc ON acc.id = f.owner_account_id
     WHERE m.extraction ? 'logo_words' AND m.verify_state <> 'ai_extracted'
       AND (p_issue_id IS NULL OR m.issue_id = p_issue_id)
       AND (p_issue_id IS NOT NULL OR m.publication_date >= current_date - v_days)
       AND (p_record_id IS NULL OR rec.id = p_record_id)
       AND rec.removed_at IS NULL AND rec.mark_text_norm IS NOT NULL AND rec.mark_text_norm <> '{}'::jsonb
       AND core.fn_record_watched(rec.id)
  LOOP
    SELECT * INTO u FROM watch.reuse_register g WHERE g.registry_id = x.registry_id;
    CONTINUE WHEN u.may_derive IS FALSE;
    v_norm := (watch.fn_normalise_mark(x.words)).norm;
    CONTINUE WHEN v_norm IS NULL OR v_norm = '{}'::jsonb;
    SELECT * INTO th FROM watch.threshold z WHERE (z.scope = 'registry' AND z.scope_id = x.registry_id) OR z.scope = 'global'
     ORDER BY (z.scope = 'registry') DESC, z.version DESC LIMIT 1;
    SELECT * INTO t FROM watch.fn_text_match(x.rnorm, v_norm, w);
    CONTINUE WHEN t.best < th.floor;
    v_past_from := CASE COALESCE(w ->> 'past_from_band', 'very_high') WHEN 'very_high' THEN th.band_very_high WHEN 'high' THEN th.band_high WHEN 'medium' THEN th.band_medium ELSE th.floor END;
    CONTINUE WHEN x.past AND t.best < v_past_from;
    v_band := CASE WHEN t.best >= th.band_very_high THEN 'very_high' WHEN t.best >= th.band_high THEN 'high' WHEN t.best >= th.band_medium THEN 'medium' ELSE 'low' END;
    SELECT COALESCE(array_agg(c ORDER BY c), '{}') INTO v_overlap FROM unnest(x.classes) c WHERE c = ANY (x.rclasses);
    v_own := COALESCE(EXISTS (SELECT 1 FROM watch.record_match h WHERE h.record_id = x.record_id AND h.mark_id = x.mark_id)
          OR (x.applicant_name IS NOT NULL AND x.owner_name IS NOT NULL AND (
                watch.fn_strip_entity(watch.fn_normalise_latin(x.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_latin(x.owner_name ->> 'en')), watch.fn_strip_entity(watch.fn_normalise_latin(x.owner_name ->> 'ar')))
             OR watch.fn_strip_entity(watch.fn_normalise_arabic(x.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_arabic(x.owner_name ->> 'ar')), watch.fn_strip_entity(watch.fn_normalise_arabic(x.owner_name ->> 'en'))))), false);
    v_logo := jsonb_build_object('band', v_band, 'score', round(t.best, 4), 'words', x.words, 'reasons', t.reasons, 'config', cfg.version, 'own', v_own);

    SELECT c.id INTO v_cand FROM watch.candidate c WHERE c.published_mark_id = x.mark_id AND c.record_id = x.record_id ORDER BY c.created_at LIMIT 1;
    IF v_cand IS NULL THEN
      IF v_run IS NULL OR v_run_issue IS DISTINCT FROM x.issue_id THEN
        INSERT INTO watch.comparison_run (issue_id, engine_version) VALUES (x.issue_id, cfg.engine)
        ON CONFLICT (issue_id, engine_version) WHERE issue_id IS NOT NULL DO UPDATE SET updated_at = now() RETURNING id INTO v_run;
        v_run_issue := x.issue_id;
      END IF;
      INSERT INTO watch.candidate (run_id, published_mark_id, record_id, score_cross_mode, score, class_overlap, explanation, logo)
      VALUES (v_run, x.mark_id, x.record_id, t.best, t.best, v_overlap,
              jsonb_build_object('engine', cfg.engine, 'config', cfg.version, 'reasons', '[]'::jsonb, 'by', 'logo',
                                 'class', CASE WHEN cardinality(v_overlap) > 0 THEN 'same' ELSE 'different' END, 'band', v_band, 'own', v_own,
                                 'mark_classes', to_jsonb(x.classes), 'record_classes', to_jsonb(x.rclasses),
                                 'held', CASE WHEN u.may_show IS NOT TRUE THEN 'reuse_show' END), v_logo)
      RETURNING id INTO v_cand;
      UPDATE watch.comparison_run SET candidates = candidates + 1, finished_at = now(), updated_at = now() WHERE id = v_run;
    ELSE
      UPDATE watch.candidate SET logo = v_logo, score_cross_mode = t.best, score = GREATEST(score, t.best), updated_at = now() WHERE id = v_cand;
    END IF;
    IF v_own THEN
      INSERT INTO watch.own_filing_suppression (record_id, published_mark_id) VALUES (x.record_id, x.mark_id) ON CONFLICT DO NOTHING;
      CONTINUE;
    END IF;
    -- Low is kept and listed on the trademark's page only, as for the words (Founder ruling 22 Nov 2026)
    CONTINUE WHEN v_band = 'low' OR u.may_show IS NOT TRUE;
    v_deadline := watch.fn_opposition_deadline(x.registry_id, x.publication_date);
    FOR a IN SELECT DISTINCT v.account_id FROM core.v_record_access v WHERE v.record_id = x.record_id AND v.account_id IS NOT NULL LOOP
      v_alert := NULL; v_old := NULL;
      SELECT al.id, al.risk_band INTO v_alert, v_old FROM watch.alert al WHERE al.candidate_id = v_cand AND al.account_id = a.account_id;
      IF v_alert IS NULL THEN
        INSERT INTO watch.alert (candidate_id, record_id, registry_id, account_id, risk_band, opposition_deadline)
        VALUES (v_cand, x.record_id, x.registry_id, a.account_id, v_band, v_deadline)
        ON CONFLICT (candidate_id, account_id) DO NOTHING RETURNING id INTO v_alert;
        IF v_alert IS NOT NULL THEN
          v_new := v_new + 1;
          INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
          VALUES (a.account_id, 'in_app', 'alert_new', x.record_id, jsonb_build_object('alert_id', v_alert, 'band', v_band, 'registry_id', x.registry_id, 'by', 'logo'), 'alert_new:' || v_alert);
        END IF;
      ELSIF v_band < v_old THEN
        UPDATE watch.alert SET risk_band = v_band, updated_at = now() WHERE id = v_alert AND status = 'new';
      END IF;
    END LOOP;
  END LOOP;
  RETURN v_new;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_compare_logo_words(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_compare_logo_words(uuid, uuid) TO meesam_worker;
REVOKE EXECUTE ON FUNCTION watch.fn_logo_run_end(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_logo_run_end(uuid, text, text) TO meesam_worker;

-- a whole issue: the words, the pictures, then the words inside the pictures (as 0143 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_compare_issue(p_issue_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE m record; n integer := 0;
BEGIN
  FOR m IN SELECT x.registry_id, x.publication_date, x.id FROM watch.published_mark x WHERE x.issue_id = p_issue_id AND x.verify_state <> 'ai_extracted' LOOP
    n := n + watch.fn_compare(m.registry_id, m.publication_date, m.id);
  END LOOP;
  n := n + watch.fn_compare_pictures(p_issue_id, NULL);
  RETURN n + watch.fn_compare_logo_words(p_issue_id, NULL);
END $$;

-- one trademark against what is already published: the words, the pictures, the words inside the pictures (as 0143 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_compare_record(p_record_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE s record; m record; n integer := 0; v_days integer; cfg watch.engine_config;
BEGIN
  IF NOT COALESCE(core.fn_record_watched(p_record_id), false) THEN RETURN 0; END IF;
  SELECT * INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  v_days := COALESCE((cfg.rules ->> 'backfill_days')::integer, 365);
  FOR s IN SELECT registry_id FROM core.record_registry_scope WHERE record_id = p_record_id LOOP
    FOR m IN SELECT x.registry_id, x.publication_date, x.id FROM watch.published_mark x
              WHERE x.registry_id = s.registry_id AND x.verify_state <> 'ai_extracted' AND x.publication_date >= current_date - v_days LOOP
      n := n + watch.fn_compare(m.registry_id, m.publication_date, m.id, p_record_id);
    END LOOP;
  END LOOP;
  n := n + watch.fn_compare_pictures(NULL, p_record_id);
  RETURN n + watch.fn_compare_logo_words(NULL, p_record_id);
END $$;

-- an alert the words inside the picture raised is not withdrawn because the printed words are only a Low match (as 0143 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_alerts_settle() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  WITH gone AS (DELETE FROM watch.alert a USING watch.candidate c WHERE c.id = a.candidate_id AND a.status = 'new' AND c.explanation ->> 'band' = 'low'
                  AND c.picture IS NULL AND COALESCE(c.logo ->> 'band', 'low') = 'low' RETURNING a.id)
  SELECT count(*)::int INTO n FROM gone;
  DELETE FROM platform.notification x WHERE x.kind = 'alert_new' AND NOT EXISTS (SELECT 1 FROM watch.alert a WHERE a.id::text = x.payload ->> 'alert_id');
  RETURN n;
END $$;

-- the e-mail names a match the words inside the picture made (as 0143 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_alert_mails_take()
RETURNS TABLE (email text, name text, locale text, account_id uuid, kind text, alerts integer, high integer, nearest_deadline date, days_left integer, items jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
BEGIN
  RETURN QUERY
  WITH fresh AS (
    UPDATE watch.alert a SET mailed_at = now() WHERE a.mailed_at IS NULL RETURNING a.id, a.account_id, a.risk_band, a.opposition_deadline
  ), grouped AS (
    SELECT f.account_id, count(*)::int AS n, (count(*) FILTER (WHERE f.risk_band IN ('very_high', 'high')))::int AS high, min(f.opposition_deadline) AS nearest, array_agg(f.id) AS ids FROM fresh f GROUP BY f.account_id
  )
  SELECT u.email::text, u.name, u.locale::text, g.account_id, 'new'::text, g.n, g.high, g.nearest, (g.nearest - current_date)::int,
         (SELECT jsonb_agg(x.item ORDER BY x.score DESC) FROM (
             SELECT watch.fn_alert_mail_item(a.id) AS item, c.score
               FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id
              WHERE a.id = ANY (g.ids) ORDER BY c.score DESC LIMIT 12) x)
    FROM grouped g JOIN core.app_user u ON u.account_id = g.account_id AND u.status = 'active';

  RETURN QUERY
  WITH steps AS (
    SELECT a.id, a.account_id, a.risk_band, a.opposition_deadline, cardinality(a.reminded_at) AS sent,
           COALESCE((registry.fn_current_profile(a.registry_id)).rules -> 'watch_alert_reminders_days',
                    (SELECT c.rules -> 'alert_reminder_days' FROM watch.engine_config c WHERE c.effective_from <= current_date ORDER BY c.version DESC LIMIT 1)) AS days
      FROM watch.alert a WHERE a.status = 'new' AND a.opposition_deadline IS NOT NULL AND a.opposition_deadline >= current_date
  ), due AS (
    SELECT s.id, s.account_id, s.risk_band, s.opposition_deadline FROM steps s
     WHERE s.sent < jsonb_array_length(COALESCE(s.days, '[]'::jsonb)) AND (s.opposition_deadline - current_date) <= (s.days ->> s.sent)::int
  ), marked AS (
    UPDATE watch.alert a SET reminded_at = a.reminded_at || now() FROM due d WHERE d.id = a.id RETURNING d.id, d.account_id, d.risk_band, d.opposition_deadline
  ), grouped AS (
    SELECT m.account_id, count(*)::int AS n, (count(*) FILTER (WHERE m.risk_band IN ('very_high', 'high')))::int AS high, min(m.opposition_deadline) AS nearest, array_agg(m.id) AS ids FROM marked m GROUP BY m.account_id
  )
  SELECT u.email::text, u.name, u.locale::text, g.account_id, 'reminder'::text, g.n, g.high, g.nearest, (g.nearest - current_date)::int,
         (SELECT jsonb_agg(x.item ORDER BY x.score DESC) FROM (
             SELECT watch.fn_alert_mail_item(a.id) AS item, c.score
               FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id
              WHERE a.id = ANY (g.ids) ORDER BY c.score DESC LIMIT 12) x)
    FROM grouped g JOIN core.app_user u ON u.account_id = g.account_id AND u.status = 'active';
END $$;

-- one line of the e-mail: which of the words, the pictures and the words inside the picture made the match
CREATE FUNCTION watch.fn_alert_mail_item(p_alert_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
  SELECT jsonb_build_object('mark', COALESCE(pm.mark_text ->> 'en', pm.mark_text ->> 'ar'), 'registry', rg.code, 'score', round(c.score * 100), 'band', a.risk_band,
                            'same_class', c.explanation ->> 'class' = 'same', 'classes', to_jsonb(pm.classes),
                            'picture', c.picture ->> 'band',
                            'logo', CASE WHEN c.logo ->> 'band' IN ('very_high', 'high', 'medium') THEN c.logo ->> 'band' END,
                            'logo_words', CASE WHEN c.logo ->> 'band' IN ('very_high', 'high', 'medium') THEN COALESCE(c.logo #>> '{words,en}', c.logo #>> '{words,ar}') END,
                            'words', COALESCE(c.explanation ->> 'by', 'words') = 'words')
    FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id AND pm.registry_id = a.registry_id
    JOIN registry.registry rg ON rg.id = a.registry_id
   WHERE a.id = p_alert_id
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_alert_mail_item(uuid) FROM PUBLIC;

COMMIT;
