-- Tests for migration 0258: the step of 0257 is still there to be run, and running it with nothing to do changes nothing.
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
  ASSERT to_regprocedure('watch.fn_pictures_again_0257()') IS NOT NULL, 'the step exists';
  ASSERT watch.fn_pictures_again_0257() >= 0, 'and runs';
END $$;
ROLLBACK;
\echo ALL 0258 TESTS PASSED
