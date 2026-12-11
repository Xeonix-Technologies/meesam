-- Tests for migration 0200: a login's own background choice.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE t200 AS SELECT * FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Owner 200"}, "country": "AE", "user": {"email": "o@x200.test", "name": "O", "locale": "en", "password_hash": "x"}}'::jsonb);
GRANT ALL ON t200 TO PUBLIC;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE r record; bad boolean := false; BEGIN
  SELECT * INTO r FROM t200;
  PERFORM set_config('meesam.account_id', r.account_id::text, true); PERFORM set_config('meesam.user_id', r.user_id::text, true);
  ASSERT core.fn_appearance_mine() = 'default', 'a login starts on the default';
  ASSERT core.fn_appearance_set('white') = 'white', 'white is set';
  ASSERT core.fn_appearance_mine() = 'white', 'and kept';
  BEGIN PERFORM core.fn_appearance_set('pink'); EXCEPTION WHEN invalid_parameter_value THEN bad := true; END;
  ASSERT bad, 'any other value is refused';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0200 TESTS PASSED
