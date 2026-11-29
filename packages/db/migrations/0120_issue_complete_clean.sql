-- 0120 — Completing an issue is clean: the earlier reading stops, and a past issue keeps only what the full set carries
-- Found 29 Nov 2026 on the Founder's first loading of past issues. Three of his folders hold a second folder
-- inside them (344 holds a copy of 352; 348 and 350 each hold a copy of 353), and the console's loader took the
-- issue number from the outer folder: issues 348 and 350 were packed with ten files of issue 353 each. The loader
-- now takes the number from the nearest folder; this migration lets the two issues be put right by loading them
-- again, which completes them (0119):
--   * a reading of the earlier file that is still waiting or under way is stopped, so that the new one is asked;
--   * in a past issue a mark that is kept as it is (accepted before) is stamped by the reading that met it again;
--   * when the reading of a past issue's replaced file ends, the marks and notices that it did not meet are taken
--     out with what hangs on them (the match to a record, an alert nobody acted on, the link to a record's news):
--     they came from another issue's files. A mark a person verified is never taken out. A current issue is not
--     swept: its completed file carries more than the earlier one, not less.
BEGIN;

-- 1. the earlier reading is stopped (as 0119 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_issue_complete(p_source_id uuid, p_issue_no text, p_object_key text, p_sha256 bytea, p_bytes bigint, p_container text, p_file_name text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, core, public, pg_temp AS $$
DECLARE v watch.publication_issue; v_me uuid := platform.current_user_id();
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO v FROM watch.publication_issue WHERE source_id = p_source_id AND issue_no = NULLIF(btrim(left(p_issue_no, 80)), '') FOR UPDATE;
  IF v.id IS NULL OR v.object_key IS NULL THEN RAISE EXCEPTION 'no such stored issue' USING ERRCODE = 'P0002'; END IF;
  IF EXISTS (SELECT 1 FROM watch.publication_issue WHERE sha256 = p_sha256) THEN RAISE EXCEPTION 'this file is already held' USING ERRCODE = 'unique_violation'; END IF;
  UPDATE watch.publication_issue
     SET object_key = p_object_key, sha256 = p_sha256, size_bytes = p_bytes, container = p_container, file_name = left(p_file_name, 200), fetched_at = now(), updated_at = now(),
         recovery_log = recovery_log || jsonb_build_object('at', now(), 'step', 'completed', 'outcome', 'the full set replaced the earlier file', 'earlier_object_key', v.object_key,
                                                           'earlier_sha256', encode(v.sha256, 'hex'), 'earlier_bytes', v.size_bytes, 'by', (SELECT name FROM core.app_user WHERE id = v_me))
   WHERE id = v.id;
  -- a reading of the earlier file that is waiting or under way is stopped: the new one reads the full set
  UPDATE watch.read_run SET status = 'stopped', error = 'The issue''s file was replaced with its full set.', finished_at = now(), updated_at = now()
   WHERE issue_id = v.id AND status IN ('queued', 'reading');
  INSERT INTO watch.fetch_run (source_id, issue_id, finished_at, outcome, detail)
  VALUES (p_source_id, v.id, now(), 'recovered'::watch.fetch_outcome,
          jsonb_build_object('issue_no', v.issue_no, 'bytes', p_bytes, 'manual', true, 'completed', true, 'by', (SELECT name FROM core.app_user WHERE id = v_me)));
  BEGIN
    PERFORM watch.fn_read_run_request(v.id, NULL);
  EXCEPTION WHEN OTHERS THEN
    UPDATE watch.publication_issue SET recovery_log = recovery_log || jsonb_build_object('at', now(), 'step', 'completed', 'outcome', 'reading not asked: ' || left(SQLERRM, 200)) WHERE id = v.id;
  END;
  RETURN v.id;
END $$;

-- 2. a kept mark of a past issue is stamped by the reading that met it (as 0067 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_read_mark_store(p_run_id uuid, p_mark jsonb) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, public, pg_temp AS $$
DECLARE r record; m watch.published_mark; v_no text := NULLIF(btrim(left(p_mark ->> 'application_no', 60)), '');
        v_page text := p_mark ->> 'page'; v_text jsonb; v_classes smallint[]; v_country text; v_extraction jsonb;
BEGIN
  SELECT u.id, u.model, i.id AS issue_id, i.published_on, i.past, s.registry_id INTO r
    FROM watch.read_run u JOIN watch.publication_issue i ON i.id = u.issue_id JOIN watch.publication_source s ON s.id = i.source_id
   WHERE u.id = p_run_id;
  IF r.id IS NULL THEN RAISE EXCEPTION 'no such reading' USING ERRCODE = 'P0002'; END IF;
  v_text := jsonb_strip_nulls(jsonb_build_object('ar', NULLIF(btrim(left(p_mark ->> 'mark_text_ar', 300)), ''), 'en', NULLIF(btrim(left(p_mark ->> 'mark_text_en', 300)), '')));
  IF v_text = '{}'::jsonb THEN v_text := NULL; END IF;
  SELECT COALESCE(array_agg(DISTINCT c::smallint ORDER BY c::smallint), '{}') INTO v_classes
    FROM jsonb_array_elements_text(CASE WHEN jsonb_typeof(p_mark -> 'classes') = 'array' THEN p_mark -> 'classes' ELSE '[]'::jsonb END) c
   WHERE c ~ '^\d{1,2}$' AND c::int BETWEEN 1 AND 45;
  v_country := upper(btrim(p_mark ->> 'applicant_country'));
  IF v_country IS NULL OR v_country !~ '^[A-Z]{2}$' THEN v_country := NULL; END IF;
  -- everything else the reader gave stays beside the mark as read, with the run and the model that read it
  v_extraction := (p_mark - ARRAY['application_no', 'mark_text_ar', 'mark_text_en', 'classes', 'applicant_name', 'applicant_country', 'agent_name'])
                  || jsonb_build_object('run_id', p_run_id, 'model', r.model);

  SELECT * INTO m FROM watch.published_mark x
   WHERE x.registry_id = r.registry_id AND x.publication_date = r.published_on AND x.issue_id = r.issue_id
     AND CASE WHEN v_no IS NOT NULL THEN core.fn_number_key(x.application_no) = core.fn_number_key(v_no)
              ELSE x.application_no IS NULL AND x.extraction ->> 'page' IS NOT DISTINCT FROM v_page END
   LIMIT 1;
  IF m.id IS NOT NULL AND m.verify_state <> 'ai_extracted' THEN
    -- kept as it is; in a past issue the reading leaves its mark, so that what a later file no longer carries can be told (0120)
    IF r.past THEN
      UPDATE watch.published_mark SET extraction = extraction || jsonb_build_object('seen_run', p_run_id)
       WHERE registry_id = m.registry_id AND publication_date = m.publication_date AND id = m.id;
    END IF;
    RETURN 'kept';
  END IF;
  IF m.id IS NOT NULL THEN
    UPDATE watch.published_mark SET application_no = v_no, mark_text = v_text, classes = v_classes,
           applicant_name = NULLIF(btrim(left(p_mark ->> 'applicant_name', 400)), ''), applicant_country = v_country,
           agent_name = NULLIF(btrim(left(p_mark ->> 'agent_name', 400)), ''), extraction = v_extraction, updated_at = now()
     WHERE registry_id = m.registry_id AND publication_date = m.publication_date AND id = m.id;
    RETURN 'updated';
  END IF;
  INSERT INTO watch.published_mark (issue_id, registry_id, publication_date, application_no, mark_text, classes, applicant_name, applicant_country, agent_name, extraction)
  VALUES (r.issue_id, r.registry_id, r.published_on, v_no, v_text, v_classes, NULLIF(btrim(left(p_mark ->> 'applicant_name', 400)), ''), v_country,
          NULLIF(btrim(left(p_mark ->> 'agent_name', 400)), ''), v_extraction);
  RETURN 'inserted';
END $$;

-- What the reading of a past issue's replaced file did not meet is taken out. Returns the marks taken out.
CREATE FUNCTION watch.fn_issue_sweep(p_run_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE r record; v_ids uuid[]; v_notices uuid[]; n integer := 0; k integer := 0;
BEGIN
  SELECT u.id, u.issue_id, u.status, u.from_page, i.past, i.recovery_log INTO r
    FROM watch.read_run u JOIN watch.publication_issue i ON i.id = u.issue_id WHERE u.id = p_run_id AND u.model = 'rules';
  IF r.id IS NULL OR NOT r.past OR r.status <> 'done' OR r.from_page IS NOT NULL OR NOT r.recovery_log @> '[{"step": "completed"}]'::jsonb THEN RETURN 0; END IF;
  -- a reading that met nothing proves nothing: the issue is left as it is
  IF NOT EXISTS (SELECT 1 FROM watch.published_mark m WHERE m.issue_id = r.issue_id AND COALESCE(m.extraction ->> 'seen_run', m.extraction ->> 'run_id') = p_run_id::text)
     AND NOT EXISTS (SELECT 1 FROM watch.published_notice t WHERE t.issue_id = r.issue_id AND t.source ->> 'run_id' = p_run_id::text) THEN RETURN 0; END IF;
  SELECT array_agg(m.id) INTO v_ids FROM watch.published_mark m
   WHERE m.issue_id = r.issue_id AND m.verify_state <> 'human_verified' AND COALESCE(m.extraction ->> 'seen_run', m.extraction ->> 'run_id') IS DISTINCT FROM p_run_id::text;
  SELECT array_agg(t.id) INTO v_notices FROM watch.published_notice t WHERE t.issue_id = r.issue_id AND t.source ->> 'run_id' IS DISTINCT FROM p_run_id::text;
  IF v_notices IS NOT NULL THEN
    DELETE FROM watch.record_news WHERE notice_id = ANY (v_notices);
    DELETE FROM watch.published_notice WHERE id = ANY (v_notices);
    k := cardinality(v_notices);
  END IF;
  IF v_ids IS NOT NULL THEN
    DELETE FROM watch.record_match WHERE mark_id = ANY (v_ids);
    DELETE FROM watch.alert a USING watch.candidate c
     WHERE c.id = a.candidate_id AND c.published_mark_id = ANY (v_ids) AND a.status = 'new'
       AND NOT EXISTS (SELECT 1 FROM core.timer t WHERE t.alert_id = a.id) AND NOT EXISTS (SELECT 1 FROM watch.alert_feedback f WHERE f.alert_id = a.id);
    DELETE FROM watch.candidate c WHERE c.published_mark_id = ANY (v_ids) AND NOT EXISTS (SELECT 1 FROM watch.alert a WHERE a.candidate_id = c.id);
    DELETE FROM watch.own_filing_suppression WHERE published_mark_id = ANY (v_ids);
    -- a mark somebody acted on stays, with its alert
    DELETE FROM watch.published_mark m WHERE m.issue_id = r.issue_id AND m.id = ANY (v_ids)
       AND NOT EXISTS (SELECT 1 FROM watch.candidate c WHERE c.published_mark_id = m.id);
    GET DIAGNOSTICS n = ROW_COUNT;
  END IF;
  IF n > 0 OR k > 0 THEN
    UPDATE watch.publication_issue SET recovery_log = recovery_log || jsonb_build_object('at', now(), 'step', 'swept', 'outcome', 'taken out, not in the full set', 'marks', n, 'notices', k)
     WHERE id = r.issue_id;
  END IF;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_issue_sweep(uuid) FROM PUBLIC, meesam_app;

-- 3. the sweep runs when the reading ends (as 0118 otherwise)
CREATE OR REPLACE FUNCTION watch.fn_read_run_accept(p_run_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE r record; n integer;
BEGIN
  -- a past issue (0118): what is read complete is accepted without a person, whatever the source's own setting
  SELECT u.id, u.issue_id, u.from_page, CASE WHEN i.past THEN 'complete' ELSE s.fetch_spec -> 'read' ->> 'accept' END AS accept INTO r
    FROM watch.read_run u JOIN watch.publication_issue i ON i.id = u.issue_id JOIN watch.publication_source s ON s.id = i.source_id
   WHERE u.id = p_run_id AND u.model = 'rules';
  IF r.id IS NULL OR r.accept IS NULL OR r.accept NOT IN ('complete_and_listed', 'complete') THEN RETURN 0; END IF;
  PERFORM set_config('meesam.bulk_compare', 'on', true);
  WITH idx AS (
    SELECT DISTINCT core.fn_number_key(x ->> 'application_no') AS k
      FROM watch.read_part p, jsonb_array_elements(CASE WHEN jsonb_typeof(p.result -> 'rows') = 'array' THEN p.result -> 'rows' ELSE '[]'::jsonb END) x
     WHERE p.run_id = p_run_id AND p.kind = 'index' AND p.status = 'done'),
  done AS (
    UPDATE watch.published_mark m
       SET verify_state = 'waived', extraction = m.extraction || jsonb_build_object('accepted', 'rules', 'accepted_at', now()), updated_at = now()
     WHERE m.issue_id = r.issue_id AND m.verify_state = 'ai_extracted' AND m.extraction ->> 'run_id' = p_run_id::text AND m.extraction ->> 'read_by' IN ('codes', 'labels')
       AND m.extraction ->> 'confidence' = '1' AND m.application_no IS NOT NULL AND cardinality(m.classes) > 0
       -- "complete_and_listed", a whole issue: the number must be in the office's own list; some pages only, or "complete": completeness decides
       AND (r.accept = 'complete' OR r.from_page IS NOT NULL OR core.fn_number_key(m.application_no) IN (SELECT k FROM idx))
    RETURNING 1)
  SELECT count(*)::int INTO n FROM done;
  PERFORM set_config('meesam.bulk_compare', '', true);
  IF n > 0 THEN PERFORM platform.enqueue_job('watch.compare_issue', jsonb_build_object('issue_id', r.issue_id), now(), 'watch.compare_issue:' || r.issue_id); END IF;
  -- a past issue whose file was replaced (0120): what the full set does not carry is taken out
  BEGIN
    PERFORM watch.fn_issue_sweep(p_run_id);
  EXCEPTION WHEN OTHERS THEN
    UPDATE watch.publication_issue SET recovery_log = recovery_log || jsonb_build_object('at', now(), 'step', 'swept', 'outcome', 'not swept: ' || left(SQLERRM, 200)) WHERE id = r.issue_id;
  END;
  RETURN n;
END $$;

COMMIT;
