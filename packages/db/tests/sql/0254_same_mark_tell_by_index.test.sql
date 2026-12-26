-- 0254: the look-up of fn_same_mark_tell goes by the indexes; what it tells is tested by 0165, 0166 and 0169
\set ON_ERROR_STOP on
BEGIN;
DO $$
BEGIN
  ASSERT (SELECT prosrc LIKE '%MATERIALIZED%' AND prosrc LIKE '%v_key%' AND proconfig::text LIKE '%jit=off%'
            FROM pg_proc WHERE oid = 'watch.fn_same_mark_tell(uuid)'::regprocedure), 'the look-up is taken in steps, with jit off';
  ASSERT watch.fn_same_mark_tell(gen_random_uuid()) = 0, 'a mark that does not exist tells nobody';
  ASSERT EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'watch' AND indexname = 'published_mark_applicant_fold'), 'the applicant index the first step uses is there';
  ASSERT EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'core' AND indexname = 'record_application_key')
     AND EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'core' AND indexname = 'record_registration_key'), 'the two number indexes the second step uses are there';
END $$;
ROLLBACK;
\echo ALL 0254 TESTS PASSED
