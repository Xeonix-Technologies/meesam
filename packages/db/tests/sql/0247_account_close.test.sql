-- Tests for migration 0247: a System Administrator closes an account and reopens it.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000247a00', 'owner_company', '{"en": "Owner 247"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000247a01', 'agency_office', '{"en": "Agency 247"}', 'AE', now(), 'staff', 'verified'),
  ('00000000-0000-0000-0000-000000247a02', 'owner_company', '{"en": "Other Owner 247"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000247c00', '00000000-0000-0000-0000-000000247a00', 'owner@x247.test', 'Owner Admin', 'company_admin', 'active', 'en'),
  ('00000000-0000-0000-0000-000000247c01', '00000000-0000-0000-0000-000000247a01', 'agency@x247.test', 'Agency Admin', 'agency_admin', 'active', 'en');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-000000247f01', '00000000-0000-0000-0000-000000247a00', '{"en": "Closing 247"}', 'word'),
  ('00000000-0000-0000-0000-000000247f02', '00000000-0000-0000-0000-000000247a02', '{"en": "Closing 247"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text, activated_at)
  SELECT '00000000-0000-0000-0000-000000247e01', '00000000-0000-0000-0000-000000247f01', g.id, '2470001', 'bulk_import', 'free_loaded', '{"en": "Closing 247"}', now() FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.record (id, mark_family_id, registry_id, application_no, entry_mode, paid_state, mark_text, activated_at)
  SELECT '00000000-0000-0000-0000-000000247e02', '00000000-0000-0000-0000-000000247f02', g.id, '2470002', 'bulk_import', 'free_loaded', '{"en": "Closing 247"}', NULL FROM registry.registry g WHERE g.code = 'AE';
INSERT INTO core.appointment (id, owner_account_id, agency_account_id, status, requested_by, accepted_at) VALUES
  ('00000000-0000-0000-0000-000000247b01', '00000000-0000-0000-0000-000000247a00', '00000000-0000-0000-0000-000000247a01', 'accepted', 'owner', now());
INSERT INTO core.appointment_record (appointment_id, record_id) VALUES
  ('00000000-0000-0000-0000-000000247b01', '00000000-0000-0000-0000-000000247e01');
-- the account's trademark is active when it is closed (a bulk row starts not active, 0104)
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-000000247e01';
SELECT set_config('t247.admin', platform.fn_staff_invite('admin@x247.test', 'Admin TwoFortySeven', 'system_admin')::text, false);

-- a login that is no System Administrator closes nothing
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000247c01', true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM platform.fn_staff_account_close('00000000-0000-0000-0000-000000247a00', 'a reason long enough'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'only a System Administrator closes an account: ' || code;
END $$;

SELECT set_config('meesam.user_id', current_setting('t247.admin'), true);
DO $$ DECLARE code text := ''; n integer; BEGIN
  BEGIN PERFORM platform.fn_staff_account_close('00000000-0000-0000-0000-000000247a00', 'no'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'a reason is needed: ' || code;
  code := '';
  BEGIN PERFORM platform.fn_staff_account_close((SELECT account_id FROM core.app_user WHERE id = current_setting('t247.admin')::uuid), 'closing the staff account'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'the staff account is never closed: ' || code;

  PERFORM platform.fn_staff_account_close('00000000-0000-0000-0000-000000247a00', 'test: the holder asked for it');
  ASSERT (SELECT removed_at IS NOT NULL FROM core.account WHERE id = '00000000-0000-0000-0000-000000247a00'), 'the account is closed';
  ASSERT (SELECT status = 'removed' FROM core.app_user WHERE id = '00000000-0000-0000-0000-000000247c00'), 'its login no longer works';
  ASSERT (SELECT removed_at IS NOT NULL FROM core.record WHERE id = '00000000-0000-0000-0000-000000247e01'), 'its trademark left every page';
  ASSERT (SELECT status = 'ended' AND ended_by = 'owner' FROM core.appointment WHERE id = '00000000-0000-0000-0000-000000247b01'), 'its appointment ended';
  ASSERT (SELECT removed_at IS NOT NULL FROM core.appointment_record WHERE appointment_id = '00000000-0000-0000-0000-000000247b01'), 'and the trademark is off the appointment';
  SELECT count(*) INTO n FROM platform.notification WHERE account_id = '00000000-0000-0000-0000-000000247a01' AND kind = 'appointment_ended';
  ASSERT n = 1, 'the agency is told the appointment ended: ' || n;
  SELECT count(*) INTO n FROM platform.fn_staff_accounts_closed() WHERE account_id = '00000000-0000-0000-0000-000000247a00' AND marks = 1 AND reason LIKE 'test:%';
  ASSERT n = 1, 'the closed account is listed for staff with its reason and count';
  SELECT count(*) INTO n FROM platform.v_admin_account WHERE id = '00000000-0000-0000-0000-000000247a00';
  ASSERT n = 0, 'and it is no longer in the list of accounts';
  code := '';
  BEGIN PERFORM platform.fn_staff_account_close('00000000-0000-0000-0000-000000247a00', 'closing it twice'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a closed account is not closed again: ' || code;
END $$;

-- the address is free again, and the number too: another account takes the number and activates it
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000247c09', '00000000-0000-0000-0000-000000247a02', 'spare@x247.test', 'Spare', 'company_admin', 'active', 'en');
UPDATE core.record SET application_no = '2470001', activated_at = now() WHERE id = '00000000-0000-0000-0000-000000247e02';

DO $$ DECLARE n integer; code text := ''; BEGIN
  n := platform.fn_staff_account_reopen('00000000-0000-0000-0000-000000247a00');
  ASSERT n = 1, 'one trademark comes back not active, its number being active elsewhere now (0248): ' || n;
  ASSERT (SELECT removed_at IS NULL FROM core.account WHERE id = '00000000-0000-0000-0000-000000247a00'), 'the account is open again';
  ASSERT (SELECT status = 'active' FROM core.app_user WHERE id = '00000000-0000-0000-0000-000000247c00'), 'its login works again';
  ASSERT (SELECT removed_at IS NULL AND activated_at IS NULL FROM core.record WHERE id = '00000000-0000-0000-0000-000000247e01'), 'that trademark came back as a copy that is not active (0248)';
  ASSERT (SELECT status = 'ended' FROM core.appointment WHERE id = '00000000-0000-0000-0000-000000247b01'), 'the appointment stays ended';
  BEGIN PERFORM platform.fn_staff_account_reopen('00000000-0000-0000-0000-000000247a00'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'an open account is not reopened: ' || code;

  -- closed again, and too old to reopen
  PERFORM platform.fn_staff_account_close('00000000-0000-0000-0000-000000247a00', 'test: closed a second time');
  UPDATE platform.account_closing SET closed_at = now() - interval '31 days' WHERE account_id = '00000000-0000-0000-0000-000000247a00' AND reopened_at IS NULL;
  code := '';
  BEGIN PERFORM platform.fn_staff_account_reopen('00000000-0000-0000-0000-000000247a00'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'after the days of the rule it cannot be reopened: ' || code;
  SELECT count(*) INTO n FROM platform.fn_staff_accounts_closed() WHERE account_id = '00000000-0000-0000-0000-000000247a00';
  ASSERT n = 0, 'and it is no longer offered for reopening';
END $$;
ROLLBACK;
\echo ALL 0247 TESTS PASSED
