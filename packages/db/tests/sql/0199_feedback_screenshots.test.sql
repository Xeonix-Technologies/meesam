-- Tests for migration 0199: a note's writer attaches its pictures once; nobody else does.
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE t199 (account_id uuid, user_id uuid, other_user uuid, fb uuid);
GRANT ALL ON t199 TO PUBLIC;
DO $$ DECLARE a record; b record; BEGIN
  SELECT * INTO a FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Owner 199"}, "country": "AE", "user": {"email": "a@x199.test", "name": "A", "locale": "en", "password_hash": "x"}}'::jsonb);
  SELECT * INTO b FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Other 199"}, "country": "AE", "user": {"email": "b@x199.test", "name": "B", "locale": "en", "password_hash": "x"}}'::jsonb);
  INSERT INTO t199 VALUES (a.account_id, a.user_id, b.user_id, NULL);
END $$;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE r record; v uuid; bad boolean := false; BEGIN
  SELECT * INTO r FROM t199;
  PERFORM set_config('meesam.account_id', r.account_id::text, true); PERFORM set_config('meesam.user_id', r.user_id::text, true);
  v := platform.fn_feedback_add('A note with a picture', '/en/records', 'en');
  UPDATE t199 SET fb = v;
  BEGIN PERFORM platform.fn_feedback_attach(v, '[{"key": "elsewhere/1.png"}]'::jsonb); EXCEPTION WHEN invalid_parameter_value THEN bad := true; END;
  ASSERT bad, 'a key outside the note''s own place is refused';
  PERFORM set_config('meesam.user_id', r.other_user::text, true);
  ASSERT NOT platform.fn_feedback_attach(v, jsonb_build_array(jsonb_build_object('key', '_feedback/' || v || '/1.png'))), 'another user attaches nothing';
  PERFORM set_config('meesam.user_id', r.user_id::text, true);
  ASSERT platform.fn_feedback_attach(v, jsonb_build_array(jsonb_build_object('key', '_feedback/' || v || '/1.png', 'name', 's.png', 'type', 'image/png', 'size', 10))), 'the writer attaches';
  ASSERT NOT platform.fn_feedback_attach(v, jsonb_build_array(jsonb_build_object('key', '_feedback/' || v || '/2.png'))), 'only once';
END $$;
RESET ROLE;
DO $$ BEGIN
  ASSERT (SELECT jsonb_array_length(attachments) FROM platform.feedback WHERE id = (SELECT fb FROM t199)) = 1, 'one picture is kept';
END $$;
ROLLBACK;
\echo ALL 0199 TESTS PASSED
