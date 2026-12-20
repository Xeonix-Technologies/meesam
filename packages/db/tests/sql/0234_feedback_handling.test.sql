-- Tests for migration 0234: a System Administrator sets a feedback message's state, kind and note; an account can do
-- none of it and sees none of it; the first to take a message stays its handler.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
CREATE TEMP TABLE t234 (account_id uuid, user_id uuid, feedback_id uuid);
GRANT ALL ON t234 TO PUBLIC;
DO $$ DECLARE a record; v_acc uuid; BEGIN
  SELECT * INTO a FROM core.sp_register_account('{"kind": "owner_individual", "name": {"en": "Owner 234"}, "country": "AE", "user": {"email": "a@x234.test", "name": "A", "locale": "en", "password_hash": "x"}}'::jsonb);
  INSERT INTO t234 (account_id, user_id) VALUES (a.account_id, a.user_id);
  SELECT id INTO v_acc FROM core.account WHERE is_staff;
  IF v_acc IS NULL THEN
    v_acc := '00000000-0000-0000-0000-000000234a00';
    INSERT INTO core.account (id, kind, name, country, is_staff, verified_at, verification_method, verification_status)
      VALUES (v_acc, 'owner_company', '{"en": "Staff 234"}', 'AE', true, now(), 'staff', 'verified');
  END IF;
  INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
    ('00000000-0000-0000-0000-000000234c00', v_acc, 'admin@x234.test', 'Admin', 'company_admin', 'active'),
    ('00000000-0000-0000-0000-000000234c01', v_acc, 'second@x234.test', 'Second', 'company_admin', 'active'),
    ('00000000-0000-0000-0000-000000234c02', v_acc, 'reviewer@x234.test', 'Reviewer', 'company_admin', 'active');
  INSERT INTO platform.staff_role (user_id, role) VALUES
    ('00000000-0000-0000-0000-000000234c00', 'system_admin'), ('00000000-0000-0000-0000-000000234c01', 'system_admin'), ('00000000-0000-0000-0000-000000234c02', 'publication_reviewer');
END $$;
SET LOCAL ROLE meesam_app;
DO $$ DECLARE r record; bad boolean := false; BEGIN
  SELECT * INTO r FROM t234;
  PERFORM set_config('meesam.account_id', r.account_id::text, true); PERFORM set_config('meesam.user_id', r.user_id::text, true);
  PERFORM platform.fn_feedback_add('A note for 234', '/en/records', 'en');
  UPDATE t234 SET feedback_id = (SELECT f.id FROM platform.feedback f WHERE f.body = 'A note for 234');
  BEGIN PERFORM platform.fn_feedback_handle((SELECT feedback_id FROM t234), 'done', NULL, NULL); EXCEPTION WHEN insufficient_privilege THEN bad := true; END;
  ASSERT bad, 'an account cannot set how its message is handled';
  bad := false;
  BEGIN PERFORM 1 FROM platform.feedback_handling; EXCEPTION WHEN insufficient_privilege THEN bad := true; END;
  ASSERT bad, 'an account cannot read the staff''s handling of a message';
END $$;
RESET ROLE;
SET LOCAL ROLE meesam_staff;
DO $$ DECLARE r record; h record; bad boolean := false; BEGIN
  SELECT * INTO r FROM t234;
  ASSERT NOT EXISTS (SELECT 1 FROM platform.feedback_handling WHERE feedback_id = r.feedback_id), 'a message nobody has touched has no row: it is new';
  PERFORM set_config('meesam.user_id', '00000000-0000-0000-0000-000000234c02', true);
  BEGIN PERFORM platform.fn_feedback_handle(r.feedback_id, 'handling', 'fault', NULL); EXCEPTION WHEN insufficient_privilege THEN bad := true; END;
  ASSERT bad, 'a publication reviewer cannot handle feedback';
  PERFORM set_config('meesam.user_id', '00000000-0000-0000-0000-000000234c00', true);
  PERFORM platform.fn_feedback_handle(r.feedback_id, 'handling', 'fault', '  looked at it  ');
  SELECT * INTO h FROM platform.feedback_handling WHERE feedback_id = r.feedback_id;
  ASSERT h.state = 'handling' AND h.sort = 'fault' AND h.staff_note = 'looked at it' AND h.handler_user_id = '00000000-0000-0000-0000-000000234c00', 'the first administrator takes it: ' || h.state || '/' || h.sort;
  PERFORM set_config('meesam.user_id', '00000000-0000-0000-0000-000000234c01', true);
  PERFORM platform.fn_feedback_handle(r.feedback_id, 'done', 'fault', 'fixed');
  SELECT * INTO h FROM platform.feedback_handling WHERE feedback_id = r.feedback_id;
  ASSERT h.state = 'done' AND h.staff_note = 'fixed' AND h.handler_user_id = '00000000-0000-0000-0000-000000234c00', 'a second administrator closes it and the handler stays the one who took it';
  PERFORM platform.fn_feedback_handle(r.feedback_id, 'new', '', '');
  SELECT * INTO h FROM platform.feedback_handling WHERE feedback_id = r.feedback_id;
  ASSERT h.state = 'new' AND h.sort IS NULL AND h.staff_note IS NULL AND h.handler_user_id IS NULL, 'back to new frees the message';
  bad := false;
  BEGIN PERFORM platform.fn_feedback_handle(r.feedback_id, 'closed', NULL, NULL); EXCEPTION WHEN invalid_parameter_value THEN bad := true; END;
  ASSERT bad, 'an unknown state is refused';
  bad := false;
  BEGIN PERFORM platform.fn_feedback_handle(gen_random_uuid(), 'done', NULL, NULL); EXCEPTION WHEN no_data_found THEN bad := true; END;
  ASSERT bad, 'a message that does not exist is refused';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0234 TESTS PASSED
