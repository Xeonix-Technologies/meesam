-- Tests for migration 0233: the lines of a trademark whose reading is in use, for the holder's page only.
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
  ASSERT has_function_privilege('meesam_app', 'watch.fn_record_print_fixes_in_use(uuid)', 'EXECUTE'), 'the app may ask';
  ASSERT NOT has_function_privilege('public', 'watch.fn_record_print_fixes_in_use(uuid)', 'EXECUTE'), 'nobody else';
  ASSERT (SELECT count(*) FROM watch.fn_record_print_fixes_in_use('00000000-0000-0000-0000-000000000233')) = 0, 'no account, no trademark: nothing';
END $$;
ROLLBACK;
\echo ALL 0233 TESTS PASSED
