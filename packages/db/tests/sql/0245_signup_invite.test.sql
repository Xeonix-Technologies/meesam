-- Tests for migration 0245: an invitation to open an account while sign-up is closed.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000245a00', 'owner_company', '{"en": "Owner 245"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000245c01', '00000000-0000-0000-0000-000000245a00', 'plain@x245.test', 'Plain', 'company_admin', 'active', 'en');
SELECT set_config('t245.admin', platform.fn_staff_invite('admin@x245.test', 'Admin TwoFortyFive', 'system_admin')::text, false);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000245c01', true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM platform.fn_signup_invite_create('new@x245.test', '\x01'::bytea, 14); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a login that is no System Administrator cannot invite: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t245.admin'), true);
DO $$ DECLARE code text := ''; v uuid; BEGIN
  BEGIN PERFORM platform.fn_signup_invite_create('not an address', '\x02'::bytea, 14); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'a text that is no address is refused: ' || code;
  code := '';
  BEGIN PERFORM platform.fn_signup_invite_create('Plain@x245.test', '\x03'::bytea, 14); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '23505', 'an address that already has a login is not invited: ' || code;
  v := platform.fn_signup_invite_create(' New@x245.test ', '\x04'::bytea, 14);
  ASSERT platform.fn_signup_invite_peek('\x04'::bytea) = 'new@x245.test', 'the link names the invited address';
  ASSERT platform.fn_signup_invite_peek('\x99'::bytea) IS NULL, 'another link names nothing';
  PERFORM platform.fn_signup_invite_create('new@x245.test', '\x05'::bytea, 14);
  ASSERT platform.fn_signup_invite_peek('\x04'::bytea) IS NULL, 'inviting again replaces the waiting invitation: the old link stops';
  ASSERT platform.fn_signup_invite_peek('\x05'::bytea) = 'new@x245.test', 'and the new link works';
  ASSERT NOT platform.fn_signup_invite_use('\x05'::bytea, 'other@x245.test'), 'the link is not spent for another address';
  ASSERT platform.fn_signup_invite_use('\x05'::bytea, 'NEW@x245.test'), 'it is spent for the invited address';
  ASSERT platform.fn_signup_invite_peek('\x05'::bytea) IS NULL, 'and works once';
  v := platform.fn_signup_invite_create('gone@x245.test', '\x06'::bytea, 14);
  PERFORM platform.fn_signup_invite_withdraw(v);
  ASSERT platform.fn_signup_invite_peek('\x06'::bytea) IS NULL, 'a withdrawn invitation opens nothing';
  ASSERT (SELECT count(*) FROM platform.fn_signup_invites() WHERE email LIKE '%@x245.test') = 3, 'System Admin lists them';
  ASSERT (SELECT state FROM platform.fn_signup_invites() WHERE email = 'gone@x245.test') = 'withdrawn', 'with their state';
END $$;
ROLLBACK;
\echo ALL 0245 TESTS PASSED
