-- 0259 — every issue of the new form is cut, also one whose marks never had a picture
-- Seen in staging's worker log 26 Dec 2026: the step of 0257 started again only the issues in which a mark had a
-- picture or a refused one (two of the six held there). An issue of the new form whose marks have no picture at all
-- is now queued too. Nothing is taken off any mark here; the job only looks at marks without a picture.
BEGIN;

CREATE FUNCTION watch.fn_pictures_missing_0259() RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE n integer := 0;
BEGIN
  SELECT count(*)::int INTO n FROM (
    SELECT platform.enqueue_job('watch.mark_pictures', jsonb_build_object('issue_id', i.issue_id), now() + interval '30 minutes', 'watch.mark_pictures:recut0259:' || i.issue_id)
      FROM (SELECT DISTINCT m.issue_id FROM watch.published_mark m
             WHERE m.extraction ->> 'part' = 'accepted_2026' AND m.issue_id IS NOT NULL AND NOT (m.extraction ? 'image_key')) i) x;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_pictures_missing_0259() FROM PUBLIC;
SELECT watch.fn_pictures_missing_0259();

COMMIT;
