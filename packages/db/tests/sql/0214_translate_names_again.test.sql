-- Tests for migration 0214: it only queues work; the queue accepts a job of this kind under the new key.
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
  PERFORM platform.enqueue_job('watch.translate', jsonb_build_object('issue_id', gen_random_uuid(), 'mark_id', gen_random_uuid(), 'lang', 'en'), now(), 'watch.translate:t214:en:r3');
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.translate' AND payload ->> 'lang' = 'en' AND status = 'queued') >= 1, 'a translation job is queued';
END $$;
\echo ALL 0214 TESTS PASSED
ROLLBACK;
