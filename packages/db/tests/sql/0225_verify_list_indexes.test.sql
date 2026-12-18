-- Tests for migration 0225: the three indexes behind the Verify marks list exist on the table of published marks.
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM pg_indexes WHERE schemaname = 'watch' AND tablename = 'published_mark'
           AND indexname IN ('published_mark_issue_state', 'published_mark_issue_by_rules', 'published_mark_issue_corrected')) = 3,
    'the three indexes of the Verify marks list are there';
END $$;
ROLLBACK;
\echo ALL 0225 TESTS PASSED
