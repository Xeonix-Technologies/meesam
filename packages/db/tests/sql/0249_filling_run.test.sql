-- Tests for migration 0249: who may ask for the filling, the rehearsal before the run, and once only.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000249a00', 'owner_company', '{"en": "Owner 249"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000249c00', '00000000-0000-0000-0000-000000249a00', 'owner@x249.test', 'Owner Admin', 'company_admin', 'active', 'en');
SELECT set_config('t249.admin', platform.fn_staff_invite('admin@x249.test', 'Admin TwoFortyNine', 'system_admin')::text, false);

SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000249c00', true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM platform.fn_fill_request('rehearsal'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'only a System Administrator asks for the filling: ' || code;
END $$;

SELECT set_config('meesam.user_id', current_setting('t249.admin'), true);
DO $$ DECLARE code text := ''; v uuid; BEGIN
  BEGIN PERFORM platform.fn_fill_request('run'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'no run before a rehearsal that ended well: ' || code;
  v := platform.fn_fill_request('rehearsal');
  ASSERT (SELECT requested_by = current_setting('t249.admin')::uuid AND registry_code = 'AE' AND ok IS NULL FROM platform.filling_run WHERE id = v), 'the request is on record with who asked';
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'platform.fill' AND payload ->> 'run_id' = v::text) = 1, 'the worker is asked once';
  code := '';
  BEGIN PERFORM platform.fn_fill_request('rehearsal'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '55006', 'one at a time: ' || code;
  UPDATE platform.filling_run SET finished_at = now(), ok = true WHERE id = v;
  v := platform.fn_fill_request('run');
  UPDATE platform.filling_run SET finished_at = now(), ok = true WHERE id = v;
  code := '';
  BEGIN PERFORM platform.fn_fill_request('run'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'production is filled once: ' || code;
  code := '';
  BEGIN PERFORM platform.fn_fill_request('rehearsal'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'and not rehearsed again after it: ' || code;
END $$;
ROLLBACK;
\echo ALL 0249 TESTS PASSED
