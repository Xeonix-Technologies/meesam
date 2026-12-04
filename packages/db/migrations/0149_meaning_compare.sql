-- 0149: likeness of meaning (Founder agreed 4 Dec 2026, built like the words inside a logo, migration 0144). Two marks that
-- mean the same, in the same or another language (SURYA and BHASKAR, both "sun"; SUN and شمس), can be confused although
-- they neither look nor sound alike. The AI reader gives the dictionary meaning of a wording in English and Arabic, or none
-- where the wording is invented or a name; the watch then compares meaning with meaning, and meaning with the other mark's
-- own wording, by the words' engine.
--   • A reading (watch.meaning_run) is started only by the watch operations lead, on one issue: the issue's accepted marks
--     and the watched trademarks of its registry that have no meaning yet; while engine_config.rules.meaning.wider is not
--     true, any issue but the first one read is refused, until the Founder has seen the cost (as 0144).
--   • What is read is kept beside the wording, never in its place: extraction.meaning on the published mark (rule 13), and
--     watch.record_meaning for a trademark (kept apart from what the account entered, read again when its wording changes).
--   • A match is strict to begin with: its figure is the words' figure times rules.meaning.weight (0.75, configuration), so
--     an identical meaning reaches Medium and no more. It is kept beside the other matches (candidate.meaning), raises an
--     alert of its band or lifts one; Low is listed only; the owner's own application raises none.
BEGIN;

INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         (array_agg(rules ORDER BY version DESC))[1] || '{"meaning": {"on": true, "wider": false, "weight": 0.75, "per_request": 40, "token_cap": 1000000, "max_items": 6000}}'::jsonb
    FROM watch.engine_config;

-- a trademark's meaning, read from its wording; `wording` is the wording it was read from, so a change of wording reads again
CREATE TABLE watch.record_meaning (
  record_id  uuid PRIMARY KEY REFERENCES core.record(id) ON DELETE CASCADE,
  wording    jsonb NOT NULL,
  meaning    jsonb NULL,                        -- {"en": …, "ar": …}; NULL where the wording has no meaning (invented, a name)
  run_id     uuid NULL,
  model      text NULL,
  read_at    timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE watch.record_meaning ENABLE ROW LEVEL SECURITY;
CREATE POLICY record_meaning_read ON watch.record_meaning FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.record_meaning TO meesam_staff, meesam_admin, meesam_worker;

CREATE TABLE watch.meaning_run (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  issue_id      uuid NOT NULL REFERENCES watch.publication_issue(id),
  model         text NOT NULL,
  status        text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'reading', 'done', 'failed', 'stopped')),
  requested_by  uuid NULL REFERENCES core.app_user(id),
  items_total   integer NOT NULL DEFAULT 0,       -- marks of the issue and trademarks of the registry to read
  items_read    integer NOT NULL DEFAULT 0,
  meanings      integer NOT NULL DEFAULT 0,       -- of which had a meaning
  requests      integer NOT NULL DEFAULT 0,
  input_tokens  bigint NOT NULL DEFAULT 0,
  output_tokens bigint NOT NULL DEFAULT 0,
  token_cap     bigint NOT NULL CHECK (token_cap > 0),
  alerts        integer NULL,
  error         text NULL,
  started_at    timestamptz NULL,
  finished_at   timestamptz NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX ON watch.meaning_run (created_at DESC);
CREATE UNIQUE INDEX meaning_run_one_active ON watch.meaning_run (issue_id) WHERE status IN ('queued', 'reading');
ALTER TABLE watch.meaning_run ENABLE ROW LEVEL SECURITY;
CREATE POLICY meaning_run_read ON watch.meaning_run FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.meaning_run TO meesam_staff, meesam_admin, meesam_worker;

-- what a run reads: the issue's accepted marks with wording not read yet, and the watched trademarks of its registry whose
-- wording has no meaning read yet (or was read from another wording)
CREATE FUNCTION watch.fn_meaning_items(p_issue_id uuid, p_limit integer)
RETURNS TABLE (kind text, id uuid, wording jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, core, public, pg_temp AS $$
  (SELECT 'mark'::text, m.id, m.mark_text FROM watch.published_mark m
    WHERE m.issue_id = p_issue_id AND m.verify_state <> 'ai_extracted' AND m.mark_text_norm IS NOT NULL AND m.mark_text_norm <> '{}'::jsonb
      AND NOT (m.extraction ? 'meaning_read') ORDER BY m.id LIMIT p_limit)
  UNION ALL
  (SELECT 'record'::text, r.id, r.mark_text FROM core.record r
     JOIN core.record_registry_scope sc ON sc.record_id = r.id
     JOIN watch.publication_issue i ON i.id = p_issue_id JOIN watch.publication_source s ON s.id = i.source_id AND s.registry_id = sc.registry_id
     LEFT JOIN watch.record_meaning rm ON rm.record_id = r.id
    WHERE r.removed_at IS NULL AND r.mark_text_norm IS NOT NULL AND r.mark_text_norm <> '{}'::jsonb AND core.fn_record_watched(r.id)
      AND (rm.record_id IS NULL OR rm.wording IS DISTINCT FROM r.mark_text)
    GROUP BY r.id, r.mark_text ORDER BY r.id LIMIT p_limit)
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_meaning_items(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_meaning_items(uuid, integer) TO meesam_worker;

CREATE FUNCTION watch.fn_meaning_run_request(p_issue_id uuid, p_model text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, core, public, pg_temp AS $$
DECLARE v_id uuid; v_model text := NULLIF(btrim(left(p_model, 80)), ''); cfg jsonb; v_reg uuid; v_n integer; v_first uuid;
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF v_model IS NULL OR v_model !~ '^[a-z0-9.-]+$' THEN RAISE EXCEPTION 'a model is required' USING ERRCODE = '22023'; END IF;
  SELECT c.rules -> 'meaning' INTO cfg FROM watch.engine_config c WHERE c.effective_from <= current_date ORDER BY c.version DESC LIMIT 1;
  IF cfg IS NULL OR COALESCE(cfg ->> 'on', 'false') <> 'true' THEN RAISE EXCEPTION 'reading meanings is switched off' USING ERRCODE = '55000'; END IF;
  SELECT s.registry_id INTO v_reg FROM watch.publication_issue x JOIN watch.publication_source s ON s.id = x.source_id WHERE x.id = p_issue_id;
  IF v_reg IS NULL THEN RAISE EXCEPTION 'no such issue' USING ERRCODE = 'P0002'; END IF;
  IF EXISTS (SELECT 1 FROM watch.reuse_register r WHERE r.registry_id = v_reg AND (r.may_store IS FALSE OR r.may_derive IS FALSE)) THEN
    RAISE EXCEPTION 'the re-use register does not allow processing this registry''s publications' USING ERRCODE = '42501';
  END IF;
  SELECT r.issue_id INTO v_first FROM watch.meaning_run r WHERE r.status <> 'failed' OR r.items_read > 0 ORDER BY r.created_at LIMIT 1;
  IF v_first IS NOT NULL AND v_first <> p_issue_id AND COALESCE(cfg ->> 'wider', 'false') <> 'true' THEN
    RAISE EXCEPTION 'meanings are read on one issue until the Founder has seen its cost' USING ERRCODE = '55006';
  END IF;
  IF EXISTS (SELECT 1 FROM watch.meaning_run r WHERE r.issue_id = p_issue_id AND r.status IN ('queued', 'reading')) THEN
    RAISE EXCEPTION 'this issue is already being read' USING ERRCODE = '23505';
  END IF;
  SELECT count(*) INTO v_n FROM watch.fn_meaning_items(p_issue_id, 100000);
  IF v_n = 0 THEN RAISE EXCEPTION 'nothing to read in this issue' USING ERRCODE = '22004'; END IF;
  IF v_n > COALESCE((cfg ->> 'max_items')::integer, 6000) THEN RAISE EXCEPTION 'too many items for one run' USING ERRCODE = '54000'; END IF;
  INSERT INTO watch.meaning_run (issue_id, model, requested_by, items_total, token_cap)
  VALUES (p_issue_id, v_model, platform.current_user_id(), v_n, GREATEST(10000, COALESCE((cfg ->> 'token_cap')::bigint, 1000000)))
  RETURNING id INTO v_id;
  PERFORM platform.enqueue_job('watch.meaning_run', jsonb_build_object('id', v_id, 'step', 0), now(), 'watch.meaning_run:' || v_id || ':0');
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_meaning_run_request(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_meaning_run_request(uuid, text) TO meesam_staff, meesam_admin;

CREATE FUNCTION watch.fn_meaning_run_stop(p_run_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE watch.meaning_run SET status = 'stopped', error = COALESCE(error, 'stopped by the watch operations lead'), finished_at = now(), updated_at = now()
   WHERE id = p_run_id AND status IN ('queued', 'reading');
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_meaning_run_stop(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_meaning_run_stop(uuid) TO meesam_staff, meesam_admin;

-- the worker's side
CREATE FUNCTION watch.fn_meaning_run_next(p_run_id uuid, p_limit integer)
RETURNS TABLE (kind text, id uuid, wording jsonb)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.meaning_run;
BEGIN
  SELECT * INTO r FROM watch.meaning_run WHERE meaning_run.id = p_run_id;
  IF r.id IS NULL OR r.status NOT IN ('queued', 'reading') THEN RETURN; END IF;
  IF r.status = 'queued' THEN UPDATE watch.meaning_run SET status = 'reading', started_at = now(), updated_at = now() WHERE meaning_run.id = p_run_id; END IF;
  RETURN QUERY SELECT * FROM watch.fn_meaning_items(r.issue_id, GREATEST(1, LEAST(COALESCE(p_limit, 40), 80)));
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_meaning_run_next(uuid, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_meaning_run_next(uuid, integer) TO meesam_worker;

-- what the reader gave for one wording: p_meaning {"en": …, "ar": …}, or an empty object for no meaning
CREATE FUNCTION watch.fn_meaning_set(p_run_id uuid, p_kind text, p_id uuid, p_meaning jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, public, pg_temp AS $$
DECLARE r watch.meaning_run; m jsonb := '{}'::jsonb; k text; v text; n integer;
BEGIN
  SELECT * INTO r FROM watch.meaning_run WHERE id = p_run_id;
  IF r.id IS NULL THEN RAISE EXCEPTION 'no such run' USING ERRCODE = 'P0002'; END IF;
  FOR k, v IN SELECT key, value FROM jsonb_each_text(COALESCE(p_meaning, '{}'::jsonb)) LOOP
    IF k IN ('en', 'ar') AND v IS NOT NULL AND btrim(v) <> '' AND lower(btrim(v)) NOT IN ('null', 'none') THEN m := m || jsonb_build_object(k, left(btrim(v), 200)); END IF;
  END LOOP;
  IF p_kind = 'mark' THEN
    UPDATE watch.published_mark pm
       SET extraction = (pm.extraction - 'meaning') || jsonb_build_object('meaning_read', jsonb_build_object('run', p_run_id, 'model', r.model, 'at', now()))
                        || CASE WHEN m <> '{}'::jsonb THEN jsonb_build_object('meaning', m) ELSE '{}'::jsonb END
     WHERE pm.issue_id = r.issue_id AND pm.id = p_id AND NOT (pm.extraction ? 'meaning_read');
    GET DIAGNOSTICS n = ROW_COUNT;
  ELSIF p_kind = 'record' THEN
    INSERT INTO watch.record_meaning (record_id, wording, meaning, run_id, model)
    SELECT rec.id, rec.mark_text, NULLIF(m, '{}'::jsonb), p_run_id, r.model FROM core.record rec WHERE rec.id = p_id
    ON CONFLICT (record_id) DO UPDATE SET wording = EXCLUDED.wording, meaning = EXCLUDED.meaning, run_id = EXCLUDED.run_id, model = EXCLUDED.model, read_at = now();
    GET DIAGNOSTICS n = ROW_COUNT;
  ELSE RAISE EXCEPTION 'unknown kind' USING ERRCODE = '22023';
  END IF;
  IF n = 0 THEN RETURN; END IF;
  UPDATE watch.meaning_run SET items_read = items_read + 1, meanings = meanings + CASE WHEN m <> '{}'::jsonb THEN 1 ELSE 0 END, updated_at = now() WHERE id = p_run_id;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_meaning_set(uuid, text, uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_meaning_set(uuid, text, uuid, jsonb) TO meesam_worker;

CREATE FUNCTION watch.fn_meaning_run_tokens(p_run_id uuid, p_in integer, p_out integer) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.meaning_run;
BEGIN
  UPDATE watch.meaning_run SET requests = requests + 1, input_tokens = input_tokens + GREATEST(0, COALESCE(p_in, 0)), output_tokens = output_tokens + GREATEST(0, COALESCE(p_out, 0)), updated_at = now()
   WHERE id = p_run_id RETURNING * INTO r;
  RETURN r.status = 'reading' AND r.input_tokens + r.output_tokens < r.token_cap;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_meaning_run_tokens(uuid, integer, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_meaning_run_tokens(uuid, integer, integer) TO meesam_worker;

ALTER TABLE watch.candidate ADD COLUMN meaning jsonb NULL;

-- the comparison: a trademark's meaning against the mark's meaning and wording, and the trademark's wording against the
-- mark's meaning; the best figure times the weight
CREATE FUNCTION watch.fn_compare_meanings(p_issue_id uuid, p_record_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE cfg watch.engine_config; w jsonb; th watch.threshold; x record; a record; t1 record; t2 record; t3 record; u watch.reuse_register;
        v_band watch.risk_band; v_old watch.risk_band; v_past_from numeric; v_run uuid; v_run_issue uuid; v_cand uuid; v_alert uuid;
        v_new integer := 0; v_days integer; v_overlap smallint[]; v_m jsonb; v_deadline date; v_own boolean; v_weight numeric;
        v_mn jsonb; v_rn jsonb; v_best numeric; v_how text; v_reasons jsonb;
BEGIN
  IF p_issue_id IS NULL AND p_record_id IS NULL THEN RETURN 0; END IF;
  SELECT * INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  w := cfg.rules;
  IF COALESCE(w #>> '{meaning,on}', 'false') <> 'true' THEN RETURN 0; END IF;
  v_weight := LEAST(1, GREATEST(0, COALESCE((w #>> '{meaning,weight}')::numeric, 0.75)));
  v_days := COALESCE((w ->> 'backfill_days')::integer, 365);
  FOR x IN
    SELECT m.id AS mark_id, m.registry_id, m.publication_date, m.issue_id, m.classes, m.applicant_name, m.mark_text_norm AS mnorm,
           m.extraction -> 'meaning' AS mmeaning, COALESCE(i.past, false) AS past, rec.id AS record_id, rec.mark_text_norm AS rnorm, rm.meaning AS rmeaning,
           acc.name AS owner_name,
           COALESCE((SELECT array_agg(n.number ORDER BY n.number) FROM core.record_class rc JOIN registry.nice_class n ON n.id = rc.nice_class_id WHERE rc.record_id = rec.id), '{}') AS rclasses
      FROM watch.published_mark m
      LEFT JOIN watch.publication_issue i ON i.id = m.issue_id
      JOIN core.record_registry_scope sc ON sc.registry_id = m.registry_id
      JOIN core.record rec ON rec.id = sc.record_id
      JOIN core.mark_family f ON f.id = rec.mark_family_id
      LEFT JOIN core.account acc ON acc.id = f.owner_account_id
      LEFT JOIN watch.record_meaning rm ON rm.record_id = rec.id AND rm.wording IS NOT DISTINCT FROM rec.mark_text
     WHERE m.verify_state <> 'ai_extracted' AND (m.extraction ? 'meaning' OR rm.meaning IS NOT NULL)
       AND (p_issue_id IS NULL OR m.issue_id = p_issue_id)
       AND (p_issue_id IS NOT NULL OR m.publication_date >= current_date - v_days)
       AND (p_record_id IS NULL OR rec.id = p_record_id)
       AND rec.removed_at IS NULL AND rec.mark_text_norm IS NOT NULL AND rec.mark_text_norm <> '{}'::jsonb
       AND core.fn_record_watched(rec.id)
  LOOP
    SELECT * INTO u FROM watch.reuse_register g WHERE g.registry_id = x.registry_id;
    CONTINUE WHEN u.may_derive IS FALSE;
    SELECT * INTO th FROM watch.threshold z WHERE (z.scope = 'registry' AND z.scope_id = x.registry_id) OR z.scope = 'global'
     ORDER BY (z.scope = 'registry') DESC, z.version DESC LIMIT 1;
    v_mn := CASE WHEN x.mmeaning IS NOT NULL THEN (watch.fn_normalise_mark(x.mmeaning)).norm END;
    v_rn := CASE WHEN x.rmeaning IS NOT NULL THEN (watch.fn_normalise_mark(x.rmeaning)).norm END;
    v_best := 0; v_how := NULL; v_reasons := '[]'::jsonb;
    IF v_rn IS NOT NULL AND v_mn IS NOT NULL THEN
      SELECT * INTO t1 FROM watch.fn_text_match(v_rn, v_mn, w);
      IF t1.best > v_best THEN v_best := t1.best; v_how := 'both'; v_reasons := t1.reasons; END IF;
    END IF;
    IF v_rn IS NOT NULL AND x.mnorm IS NOT NULL AND x.mnorm <> '{}'::jsonb THEN
      SELECT * INTO t2 FROM watch.fn_text_match(v_rn, x.mnorm, w);
      IF t2.best > v_best THEN v_best := t2.best; v_how := 'yours'; v_reasons := t2.reasons; END IF;
    END IF;
    IF v_mn IS NOT NULL THEN
      SELECT * INTO t3 FROM watch.fn_text_match(x.rnorm, v_mn, w);
      IF t3.best > v_best THEN v_best := t3.best; v_how := 'theirs'; v_reasons := t3.reasons; END IF;
    END IF;
    v_best := round(v_best * v_weight, 4);
    CONTINUE WHEN v_how IS NULL OR v_best < th.floor;
    v_past_from := CASE COALESCE(w ->> 'past_from_band', 'very_high') WHEN 'very_high' THEN th.band_very_high WHEN 'high' THEN th.band_high WHEN 'medium' THEN th.band_medium ELSE th.floor END;
    CONTINUE WHEN x.past AND v_best < v_past_from;
    v_band := CASE WHEN v_best >= th.band_very_high THEN 'very_high' WHEN v_best >= th.band_high THEN 'high' WHEN v_best >= th.band_medium THEN 'medium' ELSE 'low' END;
    SELECT COALESCE(array_agg(c ORDER BY c), '{}') INTO v_overlap FROM unnest(x.classes) c WHERE c = ANY (x.rclasses);
    v_own := COALESCE(EXISTS (SELECT 1 FROM watch.record_match h WHERE h.record_id = x.record_id AND h.mark_id = x.mark_id)
          OR (x.applicant_name IS NOT NULL AND x.owner_name IS NOT NULL AND (
                watch.fn_strip_entity(watch.fn_normalise_latin(x.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_latin(x.owner_name ->> 'en')), watch.fn_strip_entity(watch.fn_normalise_latin(x.owner_name ->> 'ar')))
             OR watch.fn_strip_entity(watch.fn_normalise_arabic(x.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_arabic(x.owner_name ->> 'ar')), watch.fn_strip_entity(watch.fn_normalise_arabic(x.owner_name ->> 'en'))))), false);
    v_m := jsonb_build_object('band', v_band, 'score', v_best, 'how', v_how, 'theirs', x.mmeaning, 'yours', x.rmeaning, 'reasons', v_reasons, 'config', cfg.version, 'own', v_own);

    SELECT c.id INTO v_cand FROM watch.candidate c WHERE c.published_mark_id = x.mark_id AND c.record_id = x.record_id ORDER BY c.created_at LIMIT 1;
    IF v_cand IS NULL THEN
      IF v_run IS NULL OR v_run_issue IS DISTINCT FROM x.issue_id THEN
        INSERT INTO watch.comparison_run (issue_id, engine_version) VALUES (x.issue_id, cfg.engine)
        ON CONFLICT (issue_id, engine_version) WHERE issue_id IS NOT NULL DO UPDATE SET updated_at = now() RETURNING id INTO v_run;
        v_run_issue := x.issue_id;
      END IF;
      INSERT INTO watch.candidate (run_id, published_mark_id, record_id, score_cross_mode, score, class_overlap, explanation, meaning)
      VALUES (v_run, x.mark_id, x.record_id, v_best, v_best, v_overlap,
              jsonb_build_object('engine', cfg.engine, 'config', cfg.version, 'reasons', '[]'::jsonb, 'by', 'meaning',
                                 'class', CASE WHEN cardinality(v_overlap) > 0 THEN 'same' ELSE 'different' END, 'band', v_band, 'own', v_own,
                                 'mark_classes', to_jsonb(x.classes), 'record_classes', to_jsonb(x.rclasses),
                                 'held', CASE WHEN u.may_show IS NOT TRUE THEN 'reuse_show' END), v_m)
      RETURNING id INTO v_cand;
      UPDATE watch.comparison_run SET candidates = candidates + 1, finished_at = now(), updated_at = now() WHERE id = v_run;
    ELSE
      UPDATE watch.candidate SET meaning = v_m, score = GREATEST(score, v_best), updated_at = now() WHERE id = v_cand;
    END IF;
    IF v_own THEN
      INSERT INTO watch.own_filing_suppression (record_id, published_mark_id) VALUES (x.record_id, x.mark_id) ON CONFLICT DO NOTHING;
      CONTINUE;
    END IF;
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
          VALUES (a.account_id, 'in_app', 'alert_new', x.record_id, jsonb_build_object('alert_id', v_alert, 'band', v_band, 'registry_id', x.registry_id, 'by', 'meaning'), 'alert_new:' || v_alert);
        END IF;
      ELSIF v_band < v_old THEN
        UPDATE watch.alert SET risk_band = v_band, updated_at = now() WHERE id = v_alert AND status = 'new';
      END IF;
    END LOOP;
  END LOOP;
  RETURN v_new;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_compare_meanings(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_compare_meanings(uuid, uuid) TO meesam_worker;

-- the end of a run: the issue is compared (also after a stop or the ceiling: what was paid for is used)
CREATE FUNCTION watch.fn_meaning_run_end(p_run_id uuid, p_status text, p_error text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.meaning_run; n integer;
BEGIN
  IF p_status NOT IN ('done', 'failed', 'stopped') THEN RAISE EXCEPTION 'not an end' USING ERRCODE = '22023'; END IF;
  SELECT * INTO r FROM watch.meaning_run WHERE id = p_run_id;
  IF r.id IS NULL THEN RETURN 0; END IF;
  n := watch.fn_compare_meanings(r.issue_id, NULL);
  UPDATE watch.meaning_run SET status = CASE WHEN status = 'stopped' THEN status ELSE p_status END, error = COALESCE(error, left(p_error, 500)),
         alerts = COALESCE(alerts, 0) + n, finished_at = COALESCE(finished_at, now()), updated_at = now()
   WHERE id = p_run_id;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_meaning_run_end(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_meaning_run_end(uuid, text, text) TO meesam_worker;

-- a whole issue and one trademark: the words, the pictures, the words inside the pictures, the meanings (as 0144 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_compare_issue(p_issue_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE m record; n integer := 0;
BEGIN
  FOR m IN SELECT x.registry_id, x.publication_date, x.id FROM watch.published_mark x WHERE x.issue_id = p_issue_id AND x.verify_state <> 'ai_extracted' LOOP
    n := n + watch.fn_compare(m.registry_id, m.publication_date, m.id);
  END LOOP;
  n := n + watch.fn_compare_pictures(p_issue_id, NULL);
  n := n + watch.fn_compare_logo_words(p_issue_id, NULL);
  RETURN n + watch.fn_compare_meanings(p_issue_id, NULL);
END $$;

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
  n := n + watch.fn_compare_logo_words(NULL, p_record_id);
  RETURN n + watch.fn_compare_meanings(NULL, p_record_id);
END $$;

-- an alert a meaning raised is not withdrawn because the printed words are only a Low match (as 0144 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_alerts_settle() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  WITH gone AS (DELETE FROM watch.alert a USING watch.candidate c WHERE c.id = a.candidate_id AND a.status = 'new' AND c.explanation ->> 'band' = 'low'
                  AND c.picture IS NULL AND COALESCE(c.logo ->> 'band', 'low') = 'low' AND COALESCE(c.meaning ->> 'band', 'low') = 'low' RETURNING a.id)
  SELECT count(*)::int INTO n FROM gone;
  DELETE FROM platform.notification x WHERE x.kind = 'alert_new' AND NOT EXISTS (SELECT 1 FROM watch.alert a WHERE a.id::text = x.payload ->> 'alert_id');
  RETURN n;
END $$;

-- one line of the e-mail names a match the meanings made (as 0144 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_alert_mail_item(p_alert_id uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
  SELECT jsonb_build_object('mark', COALESCE(pm.mark_text ->> 'en', pm.mark_text ->> 'ar'), 'registry', rg.code, 'score', round(c.score * 100), 'band', a.risk_band,
                            'same_class', c.explanation ->> 'class' = 'same', 'classes', to_jsonb(pm.classes),
                            'picture', c.picture ->> 'band',
                            'logo', CASE WHEN c.logo ->> 'band' IN ('very_high', 'high', 'medium') THEN c.logo ->> 'band' END,
                            'logo_words', CASE WHEN c.logo ->> 'band' IN ('very_high', 'high', 'medium') THEN COALESCE(c.logo #>> '{words,en}', c.logo #>> '{words,ar}') END,
                            'meaning', CASE WHEN c.meaning ->> 'band' IN ('very_high', 'high', 'medium') THEN c.meaning ->> 'band' END,
                            'meaning_text', CASE WHEN c.meaning ->> 'band' IN ('very_high', 'high', 'medium') THEN COALESCE(c.meaning #>> '{theirs,en}', c.meaning #>> '{yours,en}', c.meaning #>> '{theirs,ar}', c.meaning #>> '{yours,ar}') END,
                            'words', COALESCE(c.explanation ->> 'by', 'words') = 'words')
    FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id AND pm.registry_id = a.registry_id
    JOIN registry.registry rg ON rg.id = a.registry_id
   WHERE a.id = p_alert_id
$$;

COMMIT;
