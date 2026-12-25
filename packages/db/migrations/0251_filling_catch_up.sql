-- Founder, 24 and 25 Dec 2026 ("I will select A"): the one-time filling of production (0249) added the UAE's
-- bulletins with triggers off, so nobody was told and nothing was compared. A trademark activated after the
-- filling is compared with everything by itself; one that was already active was compared only with the issues
-- production held before. This catches those up, once: the record is matched to its own publication, the
-- bulletin's notices about it are linked (announced to nobody, as at an activation) and the ordinary comparison
-- of an activation is asked for, with its ordinary rules (a match from a past issue is kept only when Very high
-- and is not e-mailed). It does nothing where no filling has run (staging), and nothing a second time.
BEGIN;

CREATE FUNCTION watch.fn_filling_catch_up() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, platform, public, pg_temp AS $$
DECLARE f platform.filling_run; r record; n integer := 0;
BEGIN
  SELECT * INTO f FROM platform.filling_run WHERE mode = 'run' AND ok ORDER BY finished_at DESC LIMIT 1;
  IF f.id IS NULL OR f.report ? 'caught_up_at' THEN RETURN 0; END IF;
  FOR r IN SELECT c.id FROM core.record c WHERE c.removed_at IS NULL AND c.activated_at IS NOT NULL AND c.activated_at < f.finished_at LOOP
    PERFORM watch.fn_match_record(r.id);
    PERFORM watch.fn_news_link(NULL, r.id, false);
    PERFORM watch.fn_news_link_match(r.id, NULL, false);
    PERFORM platform.enqueue_job('watch.compare_record', jsonb_build_object('record_id', r.id), now(), 'watch.compare_record:' || r.id);
    n := n + 1;
  END LOOP;
  UPDATE platform.filling_run SET report = COALESCE(report, '{}'::jsonb) || jsonb_build_object('caught_up_at', now(), 'caught_up_records', n) WHERE id = f.id;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_filling_catch_up() FROM PUBLIC, meesam_app, meesam_staff;

SELECT watch.fn_filling_catch_up();

COMMIT;
