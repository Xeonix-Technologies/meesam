-- 0121 — A past issue shows Very high matches only; a holder is told when its own application is published
-- Founder rulings 29 Nov 2026, on two questions left open that day:
--   * "very high match only on both, with a message mentioning the publication date highlighted": a match found in
--     a past issue (0118) is kept only when it is Very high; it is then an alert on the Alerts page and on the
--     trademark's Watch tab, still not e-mailed, and the page says in a highlighted line that it comes from a
--     past issue and when it was published. Lower matches from a past issue are not kept at all. The band is the
--     engine's setting (rules.past_from_band), not a literal in the comparison.
--   * "Yes" to telling the holder when its own application appears among the accepted marks: the publication that
--     carries a watched record's own number (national or international) becomes a line of the record's bulletin
--     news, e-mailed once like the other notices; from a past issue, or for a record that became watched later,
--     it is shown and announced to nobody. Nothing changes the record (rule 13).
BEGIN;

-- 1. past issues: the setting, the comparison, and what was already kept below it
UPDATE watch.engine_config c SET rules = c.rules || '{"past_from_band": "very_high"}'::jsonb
 WHERE c.version = (SELECT max(version) FROM watch.engine_config) AND NOT c.rules ? 'past_from_band';

CREATE OR REPLACE FUNCTION watch.fn_compare(p_registry_id uuid, p_publication_date date, p_mark_id uuid, p_record_id uuid DEFAULT NULL) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE m watch.published_mark; cfg watch.engine_config; th watch.threshold; reg registry.registry_profile; u watch.reuse_register;
        r record; t record; v_run uuid; v_cand uuid; v_overlap smallint[]; v_score numeric; v_band watch.risk_band;
        v_own boolean; v_expl jsonb; v_deadline date; v_new integer := 0; a record; w jsonb; v_alert uuid; v_rc smallint[]; v_past boolean; v_past_from numeric;
BEGIN
  SELECT * INTO m FROM watch.published_mark WHERE registry_id = p_registry_id AND publication_date = p_publication_date AND id = p_mark_id;
  IF m.id IS NULL OR m.verify_state = 'ai_extracted' OR m.mark_text_norm IS NULL OR m.mark_text_norm = '{}'::jsonb THEN RETURN 0; END IF;
  SELECT * INTO u FROM watch.reuse_register WHERE registry_id = m.registry_id;
  IF u.may_derive IS FALSE THEN RETURN 0; END IF;
  SELECT * INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  w := cfg.rules;   -- the weights and the words that are skipped
  SELECT * INTO th FROM watch.threshold x WHERE (x.scope = 'registry' AND x.scope_id = m.registry_id) OR x.scope = 'global'
   ORDER BY (x.scope = 'registry') DESC, x.version DESC LIMIT 1;
  -- a past issue (0118) keeps a match only from the band the engine's setting names (Founder ruling 29 Nov 2026: Very high)
  SELECT i.past INTO v_past FROM watch.publication_issue i WHERE i.id = m.issue_id;
  v_past_from := CASE COALESCE(w ->> 'past_from_band', 'very_high') WHEN 'very_high' THEN th.band_very_high WHEN 'high' THEN th.band_high WHEN 'medium' THEN th.band_medium ELSE th.floor END;
  reg := registry.fn_current_profile(m.registry_id, m.publication_date);
  v_deadline := watch.fn_opposition_deadline(m.registry_id, m.publication_date);
  IF m.opposition_deadline IS DISTINCT FROM v_deadline THEN
    UPDATE watch.published_mark SET opposition_deadline = v_deadline WHERE registry_id = m.registry_id AND publication_date = m.publication_date AND id = m.id;
  END IF;

  FOR r IN
    SELECT rec.id, rec.mark_text_norm, f.owner_account_id, acc.name AS owner_name,
           COALESCE((SELECT array_agg(n.number ORDER BY n.number) FROM core.record_class rc JOIN registry.nice_class n ON n.id = rc.nice_class_id WHERE rc.record_id = rec.id), '{}') AS classes
      FROM core.record rec
      JOIN core.record_registry_scope s ON s.record_id = rec.id AND s.registry_id = m.registry_id
      JOIN core.mark_family f ON f.id = rec.mark_family_id
      LEFT JOIN core.account acc ON acc.id = f.owner_account_id
     WHERE (p_record_id IS NULL OR rec.id = p_record_id) AND rec.mark_text_norm IS NOT NULL AND rec.mark_text_norm <> '{}'::jsonb
       AND core.fn_record_watched(rec.id)
  LOOP
    SELECT * INTO t FROM watch.fn_text_match(r.mark_text_norm, m.mark_text_norm, w);
    CONTINUE WHEN t.best < th.floor;
    v_rc := r.classes;
    SELECT COALESCE(array_agg(c ORDER BY c), '{}') INTO v_overlap FROM unnest(m.classes) c WHERE c = ANY (v_rc);
    -- The class is information, not a gate (Founder ruling 22 Nov 2026): every match is kept whatever its class;
    -- the alert says whether a class is shared, and the reader decides.
    v_score := t.best;
    CONTINUE WHEN COALESCE(v_past, false) AND v_score < v_past_from;
    v_band := CASE WHEN v_score >= th.band_very_high THEN 'very_high' WHEN v_score >= th.band_high THEN 'high'
                   WHEN v_score >= th.band_medium THEN 'medium' ELSE 'low' END;
    -- the account's own publication: the same application as the trademark, or the owner's own name as applicant
    -- (a name the account does not carry in one of the two scripts must not leave this unknown: unknown is "not its own")
    v_own := COALESCE(EXISTS (SELECT 1 FROM watch.record_match x WHERE x.record_id = r.id AND x.mark_id = m.id)
          OR (m.applicant_name IS NOT NULL AND r.owner_name IS NOT NULL AND (
                watch.fn_strip_entity(watch.fn_normalise_latin(m.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_latin(r.owner_name ->> 'en')), watch.fn_strip_entity(watch.fn_normalise_latin(r.owner_name ->> 'ar')))
             OR watch.fn_strip_entity(watch.fn_normalise_arabic(m.applicant_name)) IN (watch.fn_strip_entity(watch.fn_normalise_arabic(r.owner_name ->> 'ar')), watch.fn_strip_entity(watch.fn_normalise_arabic(r.owner_name ->> 'en'))))), false);
    v_expl := jsonb_build_object('engine', cfg.engine, 'config', cfg.version, 'reasons', t.reasons, 'text_best', t.best,
                                 'class', CASE WHEN cardinality(v_overlap) > 0 THEN 'same' ELSE 'different' END,
                                 'band', v_band, 'own', v_own, 'mark_classes', to_jsonb(m.classes), 'record_classes', to_jsonb(v_rc),
                                 'held', CASE WHEN u.may_show IS NOT TRUE THEN 'reuse_show' END);

    IF v_run IS NULL THEN
      INSERT INTO watch.comparison_run (issue_id, engine_version) VALUES (m.issue_id, cfg.engine)
      ON CONFLICT (issue_id, engine_version) WHERE issue_id IS NOT NULL DO UPDATE SET updated_at = now() RETURNING id INTO v_run;
    END IF;
    SELECT c.id INTO v_cand FROM watch.candidate c WHERE c.published_mark_id = m.id AND c.record_id = r.id ORDER BY c.created_at LIMIT 1;
    IF v_cand IS NULL THEN
      INSERT INTO watch.candidate (run_id, published_mark_id, record_id, score_text, score_phonetic, score_cross_mode, score, class_overlap, explanation)
      VALUES (v_run, m.id, r.id, t.score_text, t.score_phonetic, t.score_cross, v_score, v_overlap, v_expl) RETURNING id INTO v_cand;
      UPDATE watch.comparison_run SET candidates = candidates + 1, updated_at = now() WHERE id = v_run;
    ELSE
      UPDATE watch.candidate SET score_text = t.score_text, score_phonetic = t.score_phonetic, score_cross_mode = t.score_cross, score = v_score,
             class_overlap = v_overlap, explanation = v_expl, updated_at = now() WHERE id = v_cand;
    END IF;
    IF v_own THEN
      INSERT INTO watch.own_filing_suppression (record_id, published_mark_id) VALUES (r.id, m.id) ON CONFLICT DO NOTHING;
      CONTINUE;
    END IF;
    -- Very high, High and Medium raise an alert; Low is kept and listed on the trademark's page only
    CONTINUE WHEN v_band = 'low' OR u.may_show IS NOT TRUE;
    -- one alert per account that holds the trademark (owner, appointed agency, instructed office); never shared between accounts
    FOR a IN SELECT DISTINCT x.account_id FROM core.v_record_access x WHERE x.record_id = r.id AND x.account_id IS NOT NULL LOOP
      INSERT INTO watch.alert (candidate_id, record_id, registry_id, account_id, risk_band, opposition_deadline)
      VALUES (v_cand, r.id, m.registry_id, a.account_id, v_band, v_deadline)
      ON CONFLICT (candidate_id, account_id) DO NOTHING RETURNING id INTO v_alert;
      IF v_alert IS NOT NULL THEN
        v_new := v_new + 1;
        INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
        VALUES (a.account_id, 'in_app', 'alert_new', r.id, jsonb_build_object('alert_id', v_alert, 'band', v_band, 'registry_id', m.registry_id), 'alert_new:' || v_alert);
      END IF;
    END LOOP;
  END LOOP;
  IF v_run IS NOT NULL THEN UPDATE watch.comparison_run SET finished_at = now(), updated_at = now() WHERE id = v_run; END IF;
  RETURN v_new;
END $$;

WITH low AS (
  SELECT c.id, c.created_at FROM watch.candidate c JOIN watch.published_mark m ON m.id = c.published_mark_id JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE i.past AND c.explanation ->> 'band' IS DISTINCT FROM 'very_high' AND NOT COALESCE((c.explanation ->> 'own')::boolean, false)),
gone AS (
  DELETE FROM watch.alert a USING low WHERE a.candidate_id = low.id AND a.status = 'new'
     AND NOT EXISTS (SELECT 1 FROM core.timer t WHERE t.alert_id = a.id) AND NOT EXISTS (SELECT 1 FROM watch.alert_feedback f WHERE f.alert_id = a.id)
  RETURNING a.id)
DELETE FROM platform.notification n USING gone WHERE n.kind = 'alert_new' AND n.payload ->> 'alert_id' = gone.id::text;
DELETE FROM watch.candidate c USING watch.published_mark m, watch.publication_issue i
 WHERE m.id = c.published_mark_id AND i.id = m.issue_id AND i.past AND c.explanation ->> 'band' IS DISTINCT FROM 'very_high'
   AND NOT COALESCE((c.explanation ->> 'own')::boolean, false) AND NOT EXISTS (SELECT 1 FROM watch.alert a WHERE a.candidate_id = c.id);

-- 2. the holder's own application, published
ALTER TABLE watch.record_news ADD COLUMN mark_id uuid NULL;      -- the published mark that carries the record's own number (no notice then)
CREATE INDEX record_match_mark ON watch.record_match (mark_id);

-- One published mark against the records that carry its number, or one record against its publications.
CREATE FUNCTION watch.fn_news_link_match(p_record_id uuid, p_mark_id uuid, p_tell boolean) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE x record; a record; v_id uuid; v_new boolean; v_tell boolean; n integer := 0;
BEGIN
  FOR x IN
    SELECT h.record_id, m.id AS mark_id, m.registry_id, m.publication_date, core.fn_number_key(m.application_no) AS k, i.past,
           CASE WHEN m.extraction ->> 'part' = 'madrid' THEN 'madrid' ELSE 'accepted' END AS part
      FROM watch.record_match h
      JOIN watch.published_mark m ON m.id = h.mark_id AND m.registry_id = h.registry_id AND m.publication_date = h.publication_date
      JOIN watch.publication_issue i ON i.id = m.issue_id
      JOIN core.record r ON r.id = h.record_id AND r.removed_at IS NULL
     WHERE h.matched_by = 'number' AND (p_record_id IS NULL OR h.record_id = p_record_id) AND (p_mark_id IS NULL OR h.mark_id = p_mark_id)
       AND (p_record_id IS NOT NULL OR p_mark_id IS NOT NULL)
       AND m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
       AND core.fn_record_watched(h.record_id)
       AND (SELECT g.may_show FROM watch.reuse_register g WHERE g.registry_id = m.registry_id) IS TRUE
  LOOP
    v_tell := p_tell AND NOT x.past;
    FOR a IN SELECT DISTINCT v.account_id FROM core.v_record_access v WHERE v.record_id = x.record_id AND v.account_id IS NOT NULL LOOP
      INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, mark_id, told, mailed_at)
      VALUES (x.record_id, a.account_id, x.registry_id, x.publication_date, x.part, x.k, x.mark_id, v_tell, CASE WHEN v_tell THEN NULL ELSE now() END)
      ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO UPDATE SET mark_id = EXCLUDED.mark_id
      RETURNING id, (xmax = 0) INTO v_id, v_new;
      IF v_new THEN
        n := n + 1;
        IF v_tell THEN
          INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
          VALUES (a.account_id, 'in_app', 'registry_news', x.record_id, jsonb_build_object('news_id', v_id, 'part', x.part, 'registry_id', x.registry_id, 'publication_date', x.publication_date), 'registry_news:' || v_id);
        END IF;
      END IF;
    END LOOP;
  END LOOP;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_news_link_match(uuid, uuid, boolean) FROM PUBLIC;

-- as soon as a mark is accepted and carries a record's number, the holders are told (as 0061 otherwise)
CREATE OR REPLACE FUNCTION watch.trg_mark_match() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
BEGIN
  IF NEW.verify_state <> 'ai_extracted' THEN
    IF watch.fn_match_mark(NEW.registry_id, NEW.publication_date, NEW.id) > 0 THEN PERFORM watch.fn_news_link_match(NULL, NEW.id, true); END IF;
  END IF;
  RETURN NULL;
END $$;

-- a record that becomes watched later is linked to what was already read: shown, not announced (as 0116 otherwise)
CREATE OR REPLACE FUNCTION core.trg_record_news() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, watch, platform, public, pg_temp AS $$
BEGIN
  IF NEW.removed_at IS NULL AND NEW.activated_at IS NOT NULL
     AND (OLD.activated_at IS NULL OR NEW.application_no IS DISTINCT FROM OLD.application_no OR NEW.registration_no IS DISTINCT FROM OLD.registration_no OR NEW.paid_state IS DISTINCT FROM OLD.paid_state) THEN
    PERFORM watch.fn_news_link(NULL, NEW.id, false);
    PERFORM watch.fn_news_link_match(NEW.id, NULL, false);
  END IF;
  RETURN NULL;
END $$;

-- what the bulletin said about one trademark, now with its own publication (as 0116 otherwise)
CREATE OR REPLACE FUNCTION core.fn_record_news(p_record_id uuid)
RETURNS TABLE (id uuid, part text, publication_date date, issue_no text, registry_code text, fields jsonb, file text, page integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, watch, registry, platform, public, pg_temp AS $$
  SELECT w.id, w.part, w.publication_date, i.issue_no::text, g.code::text,
         CASE WHEN pm.id IS NOT NULL THEN jsonb_strip_nulls(jsonb_build_object('classes', NULLIF(array_to_string(pm.classes, ', '), ''), 'applicant', pm.applicant_name,
                                                                               'oppose_until', watch.fn_opposition_deadline(pm.registry_id, pm.publication_date)::text))
              ELSE COALESCE(nt.fields, '{}'::jsonb) END,
         COALESCE(nt.source ->> 'file', pm.extraction ->> 'file'),
         CASE WHEN COALESCE(nt.source ->> 'page', pm.extraction ->> 'page') ~ '^\d+$' THEN COALESCE(nt.source ->> 'page', pm.extraction ->> 'page')::int END
    FROM watch.record_news w JOIN registry.registry g ON g.id = w.registry_id
    LEFT JOIN watch.published_notice nt ON nt.id = w.notice_id
    LEFT JOIN watch.published_mark pm ON pm.id = w.mark_id AND pm.registry_id = w.registry_id AND pm.publication_date = w.publication_date
    LEFT JOIN watch.publication_issue i ON i.id = COALESCE(nt.issue_id, pm.issue_id)
   WHERE w.record_id = p_record_id AND w.account_id = platform.current_account_id() AND core.fn_can_access(p_record_id, platform.current_account_id())
     AND (SELECT r.may_show FROM watch.reuse_register r WHERE r.registry_id = w.registry_id) IS TRUE
   ORDER BY w.publication_date DESC, w.created_at DESC LIMIT 100
$$;

COMMIT;
