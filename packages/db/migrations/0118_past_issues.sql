-- 0118 — Past issues are loaded by the watch lead, read without a person, and announced to nobody
-- Founder rulings 29 Nov 2026 ("1. Yes, past issues for Meesam use. 2. Yes. 3. Yes. 4. Yes."), on four questions:
--   1. a mark of a past issue that is read complete is accepted without a person;
--   2. a match found in a past issue raises no e-mail;
--   3. a notice of a past issue about a watched mark is shown on the mark's page and announced to nobody;
--   4. the watch operations lead may load past issues, many at a time. This widens rule 7 for the lead and for
--      past issues only: a current issue still comes by the fetcher, or by hand for a source switched to it.
-- "Past" is decided by the issue's date: at least so many days ago as the source's setting says
-- (fetch_spec.past_after_days; 30 where it says nothing), so that nothing whose time to oppose may still run is
-- taken this way. The Founder holds the UAE bulletins from January 2025 as folders of PDFs; the console packs
-- each folder into one archive (zip), which the reader opens like the registry's own.
BEGIN;

ALTER TABLE watch.publication_issue ADD COLUMN past boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN watch.publication_issue.past IS 'loaded by the lead as history (0118): read without a person, announced to nobody';

-- The lead adds one past issue; its reading is asked for at once. Errors: 42501 not the lead; 22023 number or date
-- missing; 22008 the date is not past; 23505 the file or the issue is already held.
CREATE FUNCTION watch.fn_past_issue_add(p_source_id uuid, p_issue_no text, p_published date, p_object_key text, p_sha256 bytea, p_bytes bigint, p_container text, p_file_name text)
RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, core, public, pg_temp AS $$
DECLARE v_id uuid; v_no text := NULLIF(btrim(left(p_issue_no, 80)), ''); v_prev watch.publication_issue; v_me uuid := platform.current_user_id(); v_days integer;
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT COALESCE(NULLIF(s.fetch_spec ->> 'past_after_days', '')::int, 30) INTO v_days FROM watch.publication_source s WHERE s.id = p_source_id AND s.active;
  IF v_days IS NULL THEN RAISE EXCEPTION 'no such source' USING ERRCODE = '42501'; END IF;
  IF v_no IS NULL OR p_published IS NULL THEN RAISE EXCEPTION 'issue number and issue date are required' USING ERRCODE = '22023'; END IF;
  IF p_published > current_date - v_days THEN RAISE EXCEPTION 'this issue is not past: it is taken the ordinary way' USING ERRCODE = '22008'; END IF;
  IF EXISTS (SELECT 1 FROM watch.publication_issue WHERE sha256 = p_sha256) THEN RAISE EXCEPTION 'this file is already held' USING ERRCODE = 'unique_violation'; END IF;
  SELECT * INTO v_prev FROM watch.publication_issue WHERE source_id = p_source_id AND issue_no = v_no FOR UPDATE;
  IF v_prev.object_key IS NOT NULL THEN RAISE EXCEPTION 'this issue is already held' USING ERRCODE = 'unique_violation'; END IF;
  IF v_prev.id IS NOT NULL THEN
    UPDATE watch.publication_issue
       SET published_on = p_published, fetched_at = now(), object_key = p_object_key, sha256 = p_sha256, size_bytes = p_bytes, container = p_container,
           file_name = left(p_file_name, 200), intake = 'manual', past = true, added_by = v_me, fetch_status = 'retried', updated_at = now()
     WHERE id = v_prev.id RETURNING id INTO v_id;
  ELSE
    INSERT INTO watch.publication_issue (source_id, issue_no, published_on, fetched_at, object_key, sha256, size_bytes, container, file_name, intake, past, added_by, fetch_status, title)
    VALUES (p_source_id, v_no, p_published, now(), p_object_key, p_sha256, p_bytes, p_container, left(p_file_name, 200), 'manual', true, v_me, 'fetched', left(p_file_name, 200))
    RETURNING id INTO v_id;
  END IF;
  INSERT INTO watch.fetch_run (source_id, issue_id, finished_at, outcome, detail)
  VALUES (p_source_id, v_id, now(), 'fetched'::watch.fetch_outcome,
          jsonb_build_object('issue_no', v_no, 'bytes', p_bytes, 'manual', true, 'past', true, 'by', (SELECT name FROM core.app_user WHERE id = v_me)));
  -- the reading is asked for at once; where it cannot be (a source not read by rules), the issue waits in the inbox
  BEGIN
    PERFORM watch.fn_read_run_request(v_id, NULL);
  EXCEPTION WHEN OTHERS THEN
    UPDATE watch.publication_issue SET recovery_log = recovery_log || jsonb_build_object('at', now(), 'step', 'past', 'outcome', 'reading not asked: ' || left(SQLERRM, 200)) WHERE id = v_id;
  END;
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_past_issue_add(uuid, text, date, text, bytea, bigint, text, text) FROM PUBLIC, meesam_app;
GRANT EXECUTE ON FUNCTION watch.fn_past_issue_add(uuid, text, date, text, bytea, bigint, text, text) TO meesam_staff, meesam_admin;

-- 1. accepted without a person (as 0087, with the past rule)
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
  RETURN n;
END $$;

-- 2. a match found in a past issue is not e-mailed: the alert is there to be read, marked as sent from the start
CREATE FUNCTION watch.trg_alert_past() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
BEGIN
  IF NEW.mailed_at IS NULL AND EXISTS (SELECT 1 FROM watch.candidate c JOIN watch.published_mark m ON m.id = c.published_mark_id JOIN watch.publication_issue i ON i.id = m.issue_id
                                        WHERE c.id = NEW.candidate_id AND i.past) THEN
    NEW.mailed_at := now();
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER alert_past BEFORE INSERT ON watch.alert FOR EACH ROW EXECUTE FUNCTION watch.trg_alert_past();

-- 3. a notice of a past issue is linked and shown, not announced (0116 told every holder)
CREATE OR REPLACE FUNCTION watch.trg_notice_news() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
BEGIN
  PERFORM watch.fn_news_link((SELECT array_agg(f.id) FROM fresh f JOIN watch.publication_issue i ON i.id = f.issue_id WHERE f.application_no IS NOT NULL AND NOT i.past), NULL, true);
  PERFORM watch.fn_news_link((SELECT array_agg(f.id) FROM fresh f JOIN watch.publication_issue i ON i.id = f.issue_id WHERE f.application_no IS NOT NULL AND i.past), NULL, false);
  RETURN NULL;
END $$;

COMMIT;
