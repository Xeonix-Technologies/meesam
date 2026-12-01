-- 0133: the watch operations lead accepts every waiting mark of one issue as read, in one step (Founder, 1 Dec 2026:
-- "I have these two issues I need to verify at once"). The marks are accepted as the reader left them, not checked by
-- a person: each carries that note, with who accepted it and when. A mark with no number stays waiting (nothing can
-- be matched to it). The lead only; a reviewer still verifies one mark at a time.
BEGIN;

CREATE FUNCTION watch.fn_issue_accept_waiting(p_issue_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); n integer;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.publication_issue i WHERE i.id = p_issue_id) THEN RAISE EXCEPTION 'no such issue' USING ERRCODE = 'P0002'; END IF;
  PERFORM set_config('meesam.bulk_compare', 'on', true);
  WITH done AS (
    UPDATE watch.published_mark m
       SET verify_state = 'waived',
           extraction = m.extraction || jsonb_build_object('accepted', 'lead_as_read', 'accepted_at', now(), 'accepted_by', v_me), updated_at = now()
     WHERE m.issue_id = p_issue_id AND m.verify_state = 'ai_extracted' AND m.application_no IS NOT NULL
    RETURNING 1)
  SELECT count(*)::int INTO n FROM done;
  PERFORM set_config('meesam.bulk_compare', '', true);
  IF n > 0 THEN PERFORM platform.enqueue_job('watch.compare_issue', jsonb_build_object('issue_id', p_issue_id), now(), 'watch.compare_issue:' || p_issue_id); END IF;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_issue_accept_waiting(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_issue_accept_waiting(uuid) TO meesam_staff, meesam_admin;

COMMIT;
