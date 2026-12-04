-- 0154: the bench page shows that the picture load is under way (downloading, unpacking, storing, vectors), and the
-- last error of its job, so that "0 stored" is never read as a failure. Staff cannot read platform.job; this function can.
DROP FUNCTION watch.fn_bench_images_state();
CREATE FUNCTION watch.fn_bench_images_state()
RETURNS TABLE (held integer, ready integer, failed integer, working boolean, step text, last_error text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
  WITH i AS (
    SELECT count(*)::int AS held, (count(*) FILTER (WHERE siglip IS NOT NULL))::int AS ready,
           (count(*) FILTER (WHERE failed IS NOT NULL))::int AS failed FROM watch.bench_image
  ), j AS (
    SELECT status, payload ->> 'step' AS step, last_error FROM platform.job
     WHERE kind = 'watch.bench_pictures' ORDER BY created_at DESC LIMIT 1
  )
  SELECT i.held, i.ready, i.failed,
         EXISTS (SELECT 1 FROM platform.job WHERE kind = 'watch.bench_pictures' AND status IN ('queued', 'running')),
         (SELECT coalesce(step, 'load') FROM j WHERE status IN ('queued', 'running')),
         (SELECT left(last_error, 300) FROM j WHERE status <> 'done')
    FROM i
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_images_state() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_images_state() TO meesam_staff, meesam_admin, meesam_worker;
