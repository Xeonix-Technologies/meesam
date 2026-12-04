\set ON_ERROR_STOP on
BEGIN;
DELETE FROM platform.job WHERE kind = 'watch.bench_pictures';
DO $$ DECLARE r record; BEGIN
  SELECT * INTO r FROM watch.fn_bench_images_state();
  IF r.working OR r.step IS NOT NULL OR r.last_error IS NOT NULL THEN RAISE EXCEPTION 'idle state wrong: %', row_to_json(r); END IF;
  INSERT INTO platform.job (kind, payload, status, priority) VALUES ('watch.bench_pictures', '{"set":"cmad"}', 'queued', 200);
  SELECT * INTO r FROM watch.fn_bench_images_state();
  IF NOT r.working OR r.step <> 'load' THEN RAISE EXCEPTION 'queued load not seen: %', row_to_json(r); END IF;
  UPDATE platform.job SET status = 'dead', last_error = 'unar: not found' WHERE kind = 'watch.bench_pictures';
  SELECT * INTO r FROM watch.fn_bench_images_state();
  IF r.working OR r.last_error <> 'unar: not found' THEN RAISE EXCEPTION 'dead job not seen: %', row_to_json(r); END IF;
END $$;
SET LOCAL ROLE meesam_staff;
SELECT working FROM watch.fn_bench_images_state();
RESET ROLE;
ROLLBACK;
\echo ALL 0154 TESTS PASSED
