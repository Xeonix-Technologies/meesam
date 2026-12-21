-- Tests for migration 0240: a login's main address changes only by its own confirmation link.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000240a00', 'owner_company', '{"en": "Owner 240"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale, backup_email, backup_confirmed_at, email_bounced_at) VALUES
  ('00000000-0000-0000-0000-000000240c00', '00000000-0000-0000-0000-000000240a00', 'old@x240.test', 'Own', 'company_admin', 'active', 'en', 'new@x240.test', now(), now()),
  ('00000000-0000-0000-0000-000000240c01', '00000000-0000-0000-0000-000000240a00', 'other@x240.test', 'Other', 'tm_manager', 'active', 'en', NULL, NULL, NULL);
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000240a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000240c00', true);
DO $$ DECLARE code text := ''; n int; BEGIN
  BEGIN PERFORM core.fn_email_change_request('not an address', '\x01'::bytea); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'a text that is no address is refused: ' || code;
  ASSERT core.fn_email_change_request(' OLD@x240.test ', '\x01'::bytea) = 'same', 'the address it already has';
  ASSERT core.fn_email_change_request('other@x240.test', '\x02'::bytea) = 'quiet', 'another login''s address is not taken, and nothing says so';
  ASSERT core.fn_email_change_mine() IS NULL, 'nothing waits after a refused request';
  ASSERT core.fn_email_change_request('New@x240.test', '\x03'::bytea) = 'sent', 'a free address waits for its link';
  ASSERT core.fn_email_change_mine() = 'new@x240.test', 'Settings shows the address that waits';
  SELECT count(*) INTO n FROM core.sp_email_change_confirm('\x09'::bytea);
  ASSERT n = 0, 'a wrong link changes nothing';
END $$;
-- the rows themselves are read as the owner of the database: the application's role reads them through functions only
RESET ROLE;
DO $$ DECLARE r record; u core.app_user; n int; BEGIN
  ASSERT (SELECT email FROM core.app_user WHERE id = '00000000-0000-0000-0000-000000240c00') = 'old@x240.test', 'the main address is not changed before the link';
  SELECT * INTO r FROM core.sp_email_change_confirm('\x03'::bytea);
  ASSERT r.old_email = 'old@x240.test' AND r.new_email = 'new@x240.test', 'the link makes the change and names both addresses';
  SELECT * INTO u FROM core.app_user WHERE id = '00000000-0000-0000-0000-000000240c00';
  ASSERT u.email = 'new@x240.test' AND u.new_email IS NULL AND u.new_email_token_hash IS NULL, 'the new address is the main one and nothing waits';
  ASSERT u.backup_email IS NULL AND u.email_bounced_at IS NULL, 'a backup equal to the new address is taken away, and the bounce mark comes off';
  SELECT count(*) INTO n FROM core.sp_email_change_confirm('\x03'::bytea);
  ASSERT n = 0, 'the link works once';
END $$;
ROLLBACK;
\echo ALL 0240 TESTS PASSED
