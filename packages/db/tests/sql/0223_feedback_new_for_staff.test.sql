-- Tests for migration 0223: the count of new feedback messages is per login and falls to zero once the page is opened.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE t223 (account_id uuid, user_id uuid, other_user uuid);
GRANT ALL ON t223 TO PUBLIC;
DO $$ DECLARE a record; b record; BEGIN
  SELECT * INTO a FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Owner 223"}, "country": "AE", "user": {"email": "a@x223.test", "name": "A", "locale": "en", "password_hash": "x"}}'::jsonb);
  SELECT * INTO b FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Other 223"}, "country": "AE", "user": {"email": "b@x223.test", "name": "B", "locale": "en", "password_hash": "x"}}'::jsonb);
  INSERT INTO t223 VALUES (a.account_id, a.user_id, b.user_id);
END $$;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE r record; bad boolean := false; BEGIN
  SELECT * INTO r FROM t223;
  PERFORM set_config('meesam.account_id', r.account_id::text, true); PERFORM set_config('meesam.user_id', r.user_id::text, true);
  PERFORM platform.fn_feedback_add('A first note for 223', '/en/records', 'en');
  BEGIN PERFORM platform.fn_feedback_new_count(r.user_id); EXCEPTION WHEN insufficient_privilege THEN bad := true; END;
  ASSERT bad, 'an account cannot ask how many messages staff have not seen';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_staff;
DO $$ DECLARE r record; n0 integer; t timestamptz; BEGIN
  SELECT * INTO r FROM t223;
  n0 := platform.fn_feedback_new_count(r.user_id);
  ASSERT n0 >= 1, 'before a first visit every message is new';
  t := platform.fn_feedback_seen(r.user_id);
  ASSERT t IS NULL, 'a first visit has no visit before it';
  ASSERT platform.fn_feedback_new_count(r.user_id) = 0, 'after the visit nothing is new';
  ASSERT platform.fn_feedback_new_count(r.other_user) = n0, 'another login still has them as new';
  ASSERT platform.fn_feedback_seen(r.user_id) IS NOT NULL, 'the next visit is given the time of the first';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0223 TESTS PASSED
