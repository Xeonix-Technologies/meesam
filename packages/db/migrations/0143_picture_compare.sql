-- 0143: pictures are compared for alerts (Founder, 3 Dec 2026: "the Watch is a main product in Meesam, let's work on
-- picture comparison and improve it … and move it to the alerts"; his answers the same morning: a picture match is
-- an alert and is e-mailed like a word match; strict levels to begin with, loosened from the cases seen).
--   1. every trademark's own image gets its vectors (core.record_image, there since 0002 and unused until now): the
--      worker job core.record_embed, queued when a record's image is set and once for the images already held;
--   2. watch.fn_compare_pictures: each accepted published picture against the pictures of the watched trademarks of
--      its registry, by SigLIP 2 and DINOv3 where both sides carry a vector of the same engine. The levels are
--      configuration (engine_config.rules.picture), never literals: with both models, both must agree; the very same
--      picture file is Very high. A match raises an alert of its band, or lifts the band of an alert the words raised;
--   3. the match is kept beside the words' own (candidate.picture, score_image), so that comparing the words again
--      does not lose it; an alert a picture raised is not withdrawn because its words are only a Low match.
-- Needs pgvector. The starting levels are an engineering start, to be tuned from real cases (RULING NEEDED in docs).
BEGIN;

-- 1. a trademark's own picture
ALTER TABLE core.record_image ADD COLUMN siglip_engine text NULL, ADD COLUMN dino_engine text NULL, ADD COLUMN failed text NULL;

CREATE FUNCTION core.fn_record_images_pending(p_dino boolean, p_limit integer, p_record_id uuid DEFAULT NULL)
RETURNS TABLE (record_id uuid, document_id uuid, object_key text, need_siglip boolean, need_dino boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
  SELECT r.id, d.id, d.object_key, (ri.siglip_embedding IS NULL), (COALESCE(p_dino, false) AND ri.dino_embedding IS NULL)
    FROM core.record r
    JOIN core.document d ON d.id = r.mark_image_doc_id AND d.removed_at IS NULL
    LEFT JOIN core.record_image ri ON ri.document_id = d.id
   WHERE r.removed_at IS NULL AND (p_record_id IS NULL OR r.id = p_record_id)
     AND (ri.id IS NULL OR (ri.failed IS NULL AND (ri.siglip_embedding IS NULL OR (COALESCE(p_dino, false) AND ri.dino_embedding IS NULL))))
   ORDER BY d.created_at LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 100), 1000))
$$;
REVOKE EXECUTE ON FUNCTION core.fn_record_images_pending(boolean, integer, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_record_images_pending(boolean, integer, uuid) TO meesam_worker;

CREATE FUNCTION core.fn_record_image_set(p_document_id uuid, p_model text, p_vector text, p_engine text, p_phash text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE v_rec uuid;
BEGIN
  IF p_model IS NULL OR p_model NOT IN ('siglip2', 'dinov3') THEN RAISE EXCEPTION 'this model is not in use' USING ERRCODE = '22023'; END IF;
  IF p_engine IS NULL OR btrim(p_engine) = '' THEN RAISE EXCEPTION 'a vector must name its engine' USING ERRCODE = '22023'; END IF;
  SELECT d.record_id INTO v_rec FROM core.document d WHERE d.id = p_document_id;
  IF v_rec IS NULL THEN RAISE EXCEPTION 'no such document' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO core.record_image (record_id, document_id) VALUES (v_rec, p_document_id) ON CONFLICT (document_id) DO NOTHING;
  IF p_model = 'siglip2' THEN
    UPDATE core.record_image SET siglip_embedding = p_vector::vector(768), siglip_engine = left(p_engine, 200), embedding_engine = left(p_engine, 200),
           phash = COALESCE(CASE WHEN p_phash ~ '^[0-9a-f]{16}$' THEN decode(p_phash, 'hex') END, phash), failed = NULL, updated_at = now()
     WHERE document_id = p_document_id;
  ELSE
    UPDATE core.record_image SET dino_embedding = p_vector::vector(768), dino_engine = left(p_engine, 200),
           phash = COALESCE(CASE WHEN p_phash ~ '^[0-9a-f]{16}$' THEN decode(p_phash, 'hex') END, phash), failed = NULL, updated_at = now()
     WHERE document_id = p_document_id;
  END IF;
  RETURN v_rec;
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_record_image_set(uuid, text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_record_image_set(uuid, text, text, text, text) TO meesam_worker;

-- a picture the service cannot open is noted and not asked again
CREATE FUNCTION core.fn_record_image_failed(p_document_id uuid, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, public, pg_temp AS $$
DECLARE v_rec uuid;
BEGIN
  SELECT d.record_id INTO v_rec FROM core.document d WHERE d.id = p_document_id;
  IF v_rec IS NULL THEN RETURN; END IF;
  INSERT INTO core.record_image (record_id, document_id, failed) VALUES (v_rec, p_document_id, left(COALESCE(NULLIF(btrim(p_reason), ''), 'not opened'), 200))
  ON CONFLICT (document_id) DO UPDATE SET failed = EXCLUDED.failed, updated_at = now();
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_record_image_failed(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_record_image_failed(uuid, text) TO meesam_worker;

CREATE FUNCTION core.trg_record_image_embed() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
BEGIN
  IF NEW.mark_image_doc_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.mark_image_doc_id IS DISTINCT FROM OLD.mark_image_doc_id) THEN
    PERFORM platform.enqueue_job('core.record_embed', jsonb_build_object('record_id', NEW.id), now(), 'core.record_embed:' || NEW.mark_image_doc_id);
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER record_image_embed AFTER INSERT OR UPDATE OF mark_image_doc_id ON core.record FOR EACH ROW EXECUTE FUNCTION core.trg_record_image_embed();

-- 2. the levels: configuration
INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         (array_agg(rules ORDER BY version DESC))[1] || '{"picture": {"on": true, "same_file": true,
            "both": {"very_high": {"siglip": 0.95, "dino": 0.88}, "high": {"siglip": 0.92, "dino": 0.80}, "medium": {"siglip": 0.90, "dino": 0.72}},
            "siglip_alone": {"very_high": 0.97, "high": 0.95, "medium": 0.93},
            "dino_alone": {"very_high": 0.93, "high": 0.88, "medium": 0.83}}}'::jsonb
    FROM watch.engine_config;

-- 3. the picture's own match, beside the words'
ALTER TABLE watch.candidate ADD COLUMN picture jsonb NULL;

CREATE FUNCTION watch.fn_compare_pictures(p_issue_id uuid, p_record_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE cfg watch.engine_config; pic jsonb; th watch.threshold; x record; a record;
        v_band watch.risk_band; v_old watch.risk_band; v_past_from watch.risk_band; v_sim numeric; v_score numeric;
        v_run uuid; v_run_issue uuid; v_cand uuid; v_alert uuid; v_new integer := 0; v_days integer; v_min_s float8; v_min_d float8;
        v_overlap smallint[]; v_pic jsonb; v_deadline date; v_own boolean;
BEGIN
  IF p_issue_id IS NULL AND p_record_id IS NULL THEN RETURN 0; END IF;
  SELECT * INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  pic := cfg.rules -> 'picture';
  IF pic IS NULL OR COALESCE(pic ->> 'on', 'false') <> 'true' THEN RETURN 0; END IF;
  v_days := COALESCE((cfg.rules ->> 'backfill_days')::integer, 365);
  v_min_s := LEAST((pic #>> '{both,medium,siglip}')::float8, (pic #>> '{siglip_alone,medium}')::float8);
  v_min_d := LEAST((pic #>> '{both,medium,dino}')::float8, (pic #>> '{dino_alone,medium}')::float8);
  v_past_from := (CASE COALESCE(cfg.rules ->> 'past_from_band', 'very_high') WHEN 'high' THEN 'high' WHEN 'medium' THEN 'medium' WHEN 'low' THEN 'low' ELSE 'very_high' END)::watch.risk_band;

  FOR x IN
    WITH recs AS MATERIALIZED (   -- the watched trademarks that carry a picture with its vectors
      SELECT rec.id AS record_id, ri.siglip_embedding AS rs, ri.siglip_engine AS rse, ri.dino_embedding AS rd, ri.dino_engine AS rde, encode(ri.phash, 'hex') AS rh, acc.name AS owner_name,
             COALESCE((SELECT array_agg(n.number ORDER BY n.number) FROM core.record_class rc JOIN registry.nice_class n ON n.id = rc.nice_class_id WHERE rc.record_id = rec.id), '{}') AS rclasses
        FROM core.record rec
        JOIN core.record_image ri ON ri.record_id = rec.id AND ri.document_id = rec.mark_image_doc_id
        JOIN core.mark_family f ON f.id = rec.mark_family_id
        LEFT JOIN core.account acc ON acc.id = f.owner_account_id
       WHERE rec.removed_at IS NULL AND (p_record_id IS NULL OR rec.id = p_record_id)
         AND (ri.siglip_embedding IS NOT NULL OR ri.dino_embedding IS NOT NULL)
         AND core.fn_record_watched(rec.id)),
    pairs AS (
      SELECT m.id AS mark_id, m.registry_id, m.publication_date, m.issue_id, m.classes, m.applicant_name, COALESCE(i.past, false) AS past,
             (u.may_show IS TRUE) AS may_show, r.record_id, r.owner_name, r.rclasses,
             CASE WHEN m.siglip_embedding IS NOT NULL AND r.rs IS NOT NULL AND m.extraction ->> 'siglip_engine' = r.rse THEN 1 - (m.siglip_embedding <=> r.rs) END AS s,
             CASE WHEN m.dino_embedding IS NOT NULL AND r.rd IS NOT NULL AND m.extraction ->> 'dino_engine' = r.rde THEN 1 - (m.dino_embedding <=> r.rd) END AS d,
             COALESCE(m.extraction ->> 'image_phash' = r.rh, false) AS same
        FROM watch.published_mark m
        LEFT JOIN watch.publication_issue i ON i.id = m.issue_id
        LEFT JOIN watch.reuse_register u ON u.registry_id = m.registry_id
        JOIN core.record_registry_scope sc ON sc.registry_id = m.registry_id
        JOIN recs r ON r.record_id = sc.record_id
       WHERE m.verify_state <> 'ai_extracted' AND m.extraction ? 'image_key'
         AND (m.siglip_embedding IS NOT NULL OR m.dino_embedding IS NOT NULL)
         AND u.may_derive IS NOT FALSE
         AND (p_issue_id IS NULL OR m.issue_id = p_issue_id)
         AND (p_issue_id IS NOT NULL OR m.publication_date >= current_date - v_days))
    SELECT q.* FROM pairs q WHERE q.same OR q.s >= v_min_s OR q.d >= v_min_d
  LOOP
    v_band := (CASE
      WHEN x.same AND COALESCE(pic ->> 'same_file', 'true') = 'true' THEN 'very_high'
      WHEN x.s IS NOT NULL AND x.d IS NOT NULL THEN
        CASE WHEN x.s >= (pic #>> '{both,very_high,siglip}')::float8 AND x.d >= (pic #>> '{both,very_high,dino}')::float8 THEN 'very_high'
             WHEN x.s >= (pic #>> '{both,high,siglip}')::float8 AND x.d >= (pic #>> '{both,high,dino}')::float8 THEN 'high'
             WHEN x.s >= (pic #>> '{both,medium,siglip}')::float8 AND x.d >= (pic #>> '{both,medium,dino}')::float8 THEN 'medium' END
      WHEN x.s IS NOT NULL THEN
        CASE WHEN x.s >= (pic #>> '{siglip_alone,very_high}')::float8 THEN 'very_high' WHEN x.s >= (pic #>> '{siglip_alone,high}')::float8 THEN 'high'
             WHEN x.s >= (pic #>> '{siglip_alone,medium}')::float8 THEN 'medium' END
      WHEN x.d IS NOT NULL THEN
        CASE WHEN x.d >= (pic #>> '{dino_alone,very_high}')::float8 THEN 'very_high' WHEN x.d >= (pic #>> '{dino_alone,high}')::float8 THEN 'high'
             WHEN x.d >= (pic #>> '{dino_alone,medium}')::float8 THEN 'medium' END
      END)::watch.risk_band;
    CONTINUE WHEN v_band IS NULL;
    -- a past issue keeps a match only from the band the engine's setting names (as for the words, 0121)
    CONTINUE WHEN x.past AND v_band > v_past_from;

    SELECT * INTO th FROM watch.threshold t WHERE (t.scope = 'registry' AND t.scope_id = x.registry_id) OR t.scope = 'global'
     ORDER BY (t.scope = 'registry') DESC, t.version DESC LIMIT 1;
    v_sim := LEAST(1, GREATEST(0, CASE WHEN x.same THEN 1 ELSE COALESCE(x.s, x.d) END))::numeric;
    -- the score an alert is ordered by is on the words' scale: the floor of the band the picture reached
    v_score := CASE v_band WHEN 'very_high' THEN GREATEST(th.band_very_high, v_sim) WHEN 'high' THEN th.band_high ELSE th.band_medium END;
    SELECT COALESCE(array_agg(c ORDER BY c), '{}') INTO v_overlap FROM unnest(x.classes) c WHERE c = ANY (x.rclasses);
    v_own := COALESCE(EXISTS (SELECT 1 FROM watch.record_match h WHERE h.record_id = x.record_id AND h.mark_id = x.mark_id)
          OR (x.applicant_name IS NOT NULL AND x.owner_name IS NOT NULL AND (
                watch.fn_strip_entity(watch.fn_normalise_latin(x.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_latin(x.owner_name ->> 'en')), watch.fn_strip_entity(watch.fn_normalise_latin(x.owner_name ->> 'ar')))
             OR watch.fn_strip_entity(watch.fn_normalise_arabic(x.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_arabic(x.owner_name ->> 'ar')), watch.fn_strip_entity(watch.fn_normalise_arabic(x.owner_name ->> 'en'))))), false);
    v_pic := jsonb_strip_nulls(jsonb_build_object('band', v_band, 'siglip', round(x.s::numeric, 4), 'dino', round(x.d::numeric, 4), 'same', x.same, 'config', cfg.version, 'own', v_own));

    SELECT c.id INTO v_cand FROM watch.candidate c WHERE c.published_mark_id = x.mark_id AND c.record_id = x.record_id ORDER BY c.created_at LIMIT 1;
    IF v_cand IS NULL THEN
      IF v_run IS NULL OR v_run_issue IS DISTINCT FROM x.issue_id THEN
        INSERT INTO watch.comparison_run (issue_id, engine_version) VALUES (x.issue_id, cfg.engine)
        ON CONFLICT (issue_id, engine_version) WHERE issue_id IS NOT NULL DO UPDATE SET updated_at = now() RETURNING id INTO v_run;
        v_run_issue := x.issue_id;
      END IF;
      INSERT INTO watch.candidate (run_id, published_mark_id, record_id, score_image, score, class_overlap, explanation, picture)
      VALUES (v_run, x.mark_id, x.record_id, v_sim, v_score, v_overlap,
              jsonb_build_object('engine', cfg.engine, 'config', cfg.version, 'reasons', '[]'::jsonb, 'by', 'picture',
                                 'class', CASE WHEN cardinality(v_overlap) > 0 THEN 'same' ELSE 'different' END, 'band', v_band, 'own', v_own,
                                 'mark_classes', to_jsonb(x.classes), 'record_classes', to_jsonb(x.rclasses),
                                 'held', CASE WHEN NOT x.may_show THEN 'reuse_show' END), v_pic)
      RETURNING id INTO v_cand;
      UPDATE watch.comparison_run SET candidates = candidates + 1, finished_at = now(), updated_at = now() WHERE id = v_run;
    ELSE
      UPDATE watch.candidate SET score_image = v_sim, picture = v_pic, score = GREATEST(score, v_score), updated_at = now() WHERE id = v_cand;
    END IF;
    IF v_own THEN
      INSERT INTO watch.own_filing_suppression (record_id, published_mark_id) VALUES (x.record_id, x.mark_id) ON CONFLICT DO NOTHING;
      CONTINUE;
    END IF;
    CONTINUE WHEN NOT x.may_show;
    v_deadline := watch.fn_opposition_deadline(x.registry_id, x.publication_date);
    -- one alert per account that holds the trademark; an alert the words already raised takes the stronger band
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
          VALUES (a.account_id, 'in_app', 'alert_new', x.record_id, jsonb_build_object('alert_id', v_alert, 'band', v_band, 'registry_id', x.registry_id, 'by', 'picture'), 'alert_new:' || v_alert);
        END IF;
      ELSIF v_band < v_old THEN
        UPDATE watch.alert SET risk_band = v_band, updated_at = now() WHERE id = v_alert AND status = 'new';
      END IF;
    END LOOP;
  END LOOP;
  RETURN v_new;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_compare_pictures(uuid, uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_compare_pictures(uuid, uuid) TO meesam_worker;

-- a whole issue: the words, then the pictures
CREATE OR REPLACE FUNCTION watch.fn_compare_issue(p_issue_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE m record; n integer := 0;
BEGIN
  FOR m IN SELECT x.registry_id, x.publication_date, x.id FROM watch.published_mark x WHERE x.issue_id = p_issue_id AND x.verify_state <> 'ai_extracted' LOOP
    n := n + watch.fn_compare(m.registry_id, m.publication_date, m.id);
  END LOOP;
  RETURN n + watch.fn_compare_pictures(p_issue_id, NULL);
END $$;

-- one trademark against what is already published: the words, then the pictures (as 0082 otherwise)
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
  RETURN n + watch.fn_compare_pictures(NULL, p_record_id);
END $$;

-- an alert a picture raised is not withdrawn because its words are only a Low match (as 0083 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_alerts_settle() RETURNS integer LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  WITH gone AS (DELETE FROM watch.alert a USING watch.candidate c WHERE c.id = a.candidate_id AND a.status = 'new' AND c.explanation ->> 'band' = 'low' AND c.picture IS NULL RETURNING a.id)
  SELECT count(*)::int INTO n FROM gone;
  DELETE FROM platform.notification x WHERE x.kind = 'alert_new' AND NOT EXISTS (SELECT 1 FROM watch.alert a WHERE a.id::text = x.payload ->> 'alert_id');
  RETURN n;
END $$;

-- the two pictures of an alert, for the account the alert belongs to (the published one only where it may be shown)
CREATE FUNCTION watch.fn_alert_pictures(p_alert_id uuid) RETURNS TABLE (published_key text, own_key text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
  SELECT CASE WHEN (SELECT g.may_show FROM watch.reuse_register g WHERE g.registry_id = a.registry_id) IS TRUE THEN m.extraction ->> 'image_key' END, d.object_key
    FROM watch.alert a
    JOIN watch.candidate c ON c.id = a.candidate_id
    JOIN watch.published_mark m ON m.id = c.published_mark_id AND m.registry_id = a.registry_id
    JOIN core.record r ON r.id = a.record_id
    LEFT JOIN core.document d ON d.id = r.mark_image_doc_id AND d.removed_at IS NULL
   WHERE a.id = p_alert_id AND a.account_id = platform.current_account_id()
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_alert_pictures(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_alert_pictures(uuid) TO meesam_app;

-- the e-mail names a match found by the picture (as 0083 otherwise)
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
             SELECT jsonb_build_object('mark', COALESCE(pm.mark_text ->> 'en', pm.mark_text ->> 'ar'), 'registry', rg.code, 'score', round(c.score * 100), 'band', a.risk_band,
                                       'same_class', c.explanation ->> 'class' = 'same', 'classes', to_jsonb(pm.classes),
                                       'picture', c.picture ->> 'band', 'words', COALESCE(c.explanation ->> 'by', 'words') <> 'picture') AS item, c.score
               FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id AND pm.registry_id = a.registry_id
               JOIN registry.registry rg ON rg.id = a.registry_id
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
             SELECT jsonb_build_object('mark', COALESCE(pm.mark_text ->> 'en', pm.mark_text ->> 'ar'), 'registry', rg.code, 'score', round(c.score * 100), 'band', a.risk_band,
                                       'same_class', c.explanation ->> 'class' = 'same', 'classes', to_jsonb(pm.classes),
                                       'picture', c.picture ->> 'band', 'words', COALESCE(c.explanation ->> 'by', 'words') <> 'picture') AS item, c.score
               FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark pm ON pm.id = c.published_mark_id AND pm.registry_id = a.registry_id
               JOIN registry.registry rg ON rg.id = a.registry_id
              WHERE a.id = ANY (g.ids) ORDER BY c.score DESC LIMIT 12) x)
    FROM grouped g JOIN core.app_user u ON u.account_id = g.account_id AND u.status = 'active';
END $$;

-- the images already held get their vectors: one job, which works through them in rounds
SELECT platform.enqueue_job('core.record_embed', '{}'::jsonb, now(), 'core.record_embed:all')
 WHERE EXISTS (SELECT 1 FROM core.record WHERE mark_image_doc_id IS NOT NULL AND removed_at IS NULL);

COMMIT;
