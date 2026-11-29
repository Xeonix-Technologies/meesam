-- Tests for migration 0122: a reading is taken before pictures and fingerprints, whatever was queued first.
BEGIN;
SET client_min_messages = warning;
DELETE FROM platform.job WHERE status = 'queued';
SELECT platform.enqueue_job('watch.mark_embed', '{"t": 122}'::jsonb, now() - interval '3 hours', 't122:embed');
SELECT platform.enqueue_job('watch.mark_pictures', '{"t": 122}'::jsonb, now() - interval '2 hours', 't122:pictures');
SELECT platform.enqueue_job('watch.compare_issue', '{"t": 122}'::jsonb, now() - interval '1 hour', 't122:compare');
SELECT platform.enqueue_job('watch.read_run', '{"t": 122}'::jsonb, now(), 't122:read');
SELECT platform.enqueue_job('watch.mark_embed', '{"t": 122}'::jsonb, now(), 't122:urgent', 10::smallint);
DO $$ DECLARE got text[]; BEGIN
  SELECT array_agg(x.dedupe_key ORDER BY x.priority, x.run_at) INTO got FROM platform.job x WHERE x.dedupe_key LIKE 't122:%';
  ASSERT got = ARRAY['t122:urgent', 't122:read', 't122:compare', 't122:pictures', 't122:embed'], 'the order: ' || array_to_string(got, ', ');
  ASSERT (SELECT kind FROM platform.claim_jobs('t122', 2) ORDER BY priority DESC LIMIT 1) = 'watch.read_run', 'the worker takes the reading before what was queued hours earlier';
END $$;
ROLLBACK;
\echo ALL 0122 TESTS PASSED
