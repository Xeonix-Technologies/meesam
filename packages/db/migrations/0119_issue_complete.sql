-- 0119 — The lead completes an issue Meesam already holds
-- Founder ruling 29 Nov 2026 ("yes"), after his attempt to add the UAE bulletin 354: Meesam held it with only
-- part of its files (an issue added by hand may be one PDF taken out of the registry's archive, 0047), and neither
-- the collection by hand nor the loading of past issues (0118) took the full set, since the number was held.
-- Ruled: the watch operations lead may replace the stored file of an issue Meesam already holds, to complete it.
-- The earlier file is not deleted: its place in storage and its checksum are written to the issue's log. The
-- issue is read again at once. Reading again is safe: a mark a person has verified is kept as it is, one still
-- waiting is refreshed, a new one is added (0067); the notices of a part replace the earlier ones and a holder
-- already told is not told again (0116). The issue keeps what it is: a current issue stays current (its marks are
-- verified by a person, its alerts and news are e-mailed), a past issue stays past (0118).
BEGIN;

CREATE FUNCTION watch.fn_issue_complete(p_source_id uuid, p_issue_no text, p_object_key text, p_sha256 bytea, p_bytes bigint, p_container text, p_file_name text)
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
REVOKE EXECUTE ON FUNCTION watch.fn_issue_complete(uuid, text, text, bytea, bigint, text, text) FROM PUBLIC, meesam_app;
GRANT EXECUTE ON FUNCTION watch.fn_issue_complete(uuid, text, text, bytea, bigint, text, text) TO meesam_staff, meesam_admin;

COMMIT;
