-- Founder's question of 25 Dec 2026 ("How can I fix the issue date when I add a wrong one"): an issue added by
-- hand could not be corrected; adding it again is refused because the file is already held.
-- The watch operations lead corrects the number and the date of an issue added by hand, as long as nothing has
-- been read from it (a read mark is filed under its issue's date). The earlier number and date stay in the
-- issue's log. Errors: 42501 not the lead; P0002 no such issue; 22023 number or date missing, or the issue did
-- not come by hand; 22008 the date is in the future; 23505 another issue of the source has this number;
-- 55006 marks or notices were already read from it.
BEGIN;

CREATE FUNCTION watch.fn_issue_correct(p_issue_id uuid, p_issue_no text, p_published date) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, core, public, pg_temp AS $$
DECLARE i watch.publication_issue; v_no text := NULLIF(btrim(left(p_issue_no, 80)), ''); v_me uuid := platform.current_user_id();
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO i FROM watch.publication_issue WHERE id = p_issue_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'no such issue' USING ERRCODE = 'P0002'; END IF;
  IF v_no IS NULL OR p_published IS NULL OR i.intake IS DISTINCT FROM 'manual' THEN
    RAISE EXCEPTION 'number and date are required, and only an issue added by hand is corrected' USING ERRCODE = '22023';
  END IF;
  IF p_published > current_date + 1 THEN RAISE EXCEPTION 'the issue date is in the future' USING ERRCODE = '22008'; END IF;
  v_no := regexp_replace(v_no, '\s*[/\\_]\s*|\s+-\s+', '-', 'g');
  IF EXISTS (SELECT 1 FROM watch.publication_issue o WHERE o.source_id = i.source_id AND o.id <> i.id
                AND watch.fn_issue_key(o.issue_no) = watch.fn_issue_key(v_no)) THEN
    RAISE EXCEPTION 'another issue of this source has this number' USING ERRCODE = 'unique_violation';
  END IF;
  IF EXISTS (SELECT 1 FROM watch.published_mark m WHERE m.issue_id = i.id)
     OR EXISTS (SELECT 1 FROM watch.published_notice n WHERE n.issue_id = i.id) THEN
    RAISE EXCEPTION 'this issue has been read; its date is no longer corrected here' USING ERRCODE = '55006';
  END IF;
  IF i.issue_no = v_no AND i.published_on IS NOT DISTINCT FROM p_published THEN RETURN; END IF;
  UPDATE watch.publication_issue
     SET issue_no = v_no, published_on = p_published, updated_at = now(),
         recovery_log = recovery_log || jsonb_build_object('at', now(), 'step', 'corrected', 'outcome',
           'number ' || i.issue_no || ' -> ' || v_no || ', date ' || COALESCE(i.published_on::text, 'none') || ' -> ' || p_published::text,
           'by', (SELECT name FROM core.app_user WHERE id = v_me))
   WHERE id = i.id;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_issue_correct(uuid, text, date) FROM PUBLIC, meesam_app;
GRANT EXECUTE ON FUNCTION watch.fn_issue_correct(uuid, text, date) TO meesam_staff;

COMMIT;
