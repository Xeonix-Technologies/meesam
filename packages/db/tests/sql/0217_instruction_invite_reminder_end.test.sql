-- Tests for migration 0217: an invitation to an office not on Meesam is reminded once and ends by itself.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000217a00', 'owner_company', '{"en": "Owner 217"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-000000217c00', '00000000-0000-0000-0000-000000217a00', 'own@x217.test', 'Own', 'company_admin', 'active', 'ar');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES ('00000000-0000-0000-0000-000000217f01', '00000000-0000-0000-0000-000000217a00', '{"en": "mark"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-000000217e01', '00000000-0000-0000-0000-000000217f01', g.id, 'existing', 'free_loaded', '{"en": "mark"}' FROM registry.registry g WHERE g.code = 'AE';

DO $$
DECLARE v_reg uuid; cal jsonb; r platform.instruction_invite_rule;
BEGIN
  SELECT * INTO r FROM platform.instruction_invite_rule;
  ASSERT r.remind_working_days = 3 AND r.end_days = 7, 'the ruled periods are the configuration: 3 working days, 7 days';
  SELECT id INTO v_reg FROM registry.registry WHERE code = 'AE';
  SELECT p.rules -> 'calendar' INTO cal FROM registry.registry_profile p WHERE p.registry_id = v_reg AND p.effective_from <= DATE '2026-09-11' ORDER BY p.effective_from DESC, p.version DESC LIMIT 1;
  -- 11 Sep 2026 is a Friday: with a Saturday and Sunday weekend and no holiday that week, three working days later is Wednesday the 16th
  IF cal -> 'weekend' @> '6'::jsonb AND cal -> 'weekend' @> '0'::jsonb AND NOT COALESCE(cal -> 'holidays', '[]'::jsonb) ?| ARRAY['2026-09-14', '2026-09-15', '2026-09-16'] THEN
    ASSERT registry.fn_add_working_days(v_reg, DATE '2026-09-11', 3) = DATE '2026-09-16', 'the weekend of the registry is not counted';
  END IF;
  ASSERT registry.fn_add_working_days(v_reg, DATE '2026-09-11', 0) = DATE '2026-09-11', 'no days, the same date';
END $$;

SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000217a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000217c00', true);
DO $$
DECLARE a record; v core.instruction_invite;
BEGIN
  SELECT * INTO a FROM core.fn_instruction_by_email('00000000-0000-0000-0000-000000217e01', 'office@x217.test', 'please file');
  ASSERT a.outcome = 'invited', 'the first sending is an invitation';
  SELECT * INTO v FROM core.instruction_invite WHERE id = a.invite_id;
  ASSERT v.ends_at = v.created_at + interval '7 days', 'the invitation ends seven days after it was sent';
  ASSERT v.remind_at > v.created_at AND v.remind_at < v.ends_at AND v.reminded_at IS NULL, 'the reminder falls between the sending and the end';
END $$;
RESET ROLE;

DO $$
DECLARE n integer; t record; v_id uuid;
BEGIN
  SELECT id INTO v_id FROM core.instruction_invite WHERE record_id = '00000000-0000-0000-0000-000000217e01';
  ASSERT (SELECT count(*) FROM core.fn_instruction_invite_reminders_take() WHERE invite_id = v_id) = 0, 'no reminder before its day';
  UPDATE core.instruction_invite SET remind_at = now() - interval '1 hour' WHERE id = v_id;
  SELECT * INTO t FROM core.fn_instruction_invite_reminders_take() WHERE invite_id = v_id;
  ASSERT t.email = 'office@x217.test' AND t.locale = 'ar' AND t.note = 'please file' AND t.registry_code = 'AE', 'the reminder goes to the office, in the language of the person who invited it';
  ASSERT (SELECT reminded_at IS NOT NULL AND status = 'pending' FROM core.instruction_invite WHERE id = v_id), 'the reminder is recorded and the invitation still waits';
  ASSERT (SELECT count(*) FROM core.fn_instruction_invite_reminders_take() WHERE invite_id = v_id) = 0, 'the office is reminded once';

  ASSERT (SELECT count(*) FROM core.fn_instruction_invites_end_take() WHERE invite_id = v_id) = 0, 'not ended before its time';
  UPDATE core.instruction_invite SET ends_at = now() - interval '1 hour' WHERE id = v_id;
  SELECT count(*) INTO n FROM core.fn_instruction_invites_end_take() WHERE invite_id = v_id AND email = 'own@x217.test' AND office = 'office@x217.test';
  ASSERT n = 1, 'the sender''s people are told that the invitation ended';
  ASSERT (SELECT status = 'ended' AND closed_at IS NOT NULL FROM core.instruction_invite WHERE id = v_id), 'the invitation is ended';
  ASSERT (SELECT count(*) FROM core.fn_instruction_invites_end_take() WHERE invite_id = v_id) = 0, 'ended once, told once';
END $$;

-- an office that has started its account is neither reminded nor ended
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000217a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000217c00', true);
DO $$
DECLARE a record;
BEGIN
  SELECT * INTO a FROM core.fn_instruction_by_email('00000000-0000-0000-0000-000000217e01', 'office@x217.test');
  ASSERT a.outcome = 'invited', 'after an invitation ended, the office can be invited again';
END $$;
RESET ROLE;
INSERT INTO core.account (id, kind, name, country, verification_status) VALUES
  ('00000000-0000-0000-0000-000000217b00', 'agency_office', '{"en": "Office 217"}', 'TR', 'pending_review');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000217c02', '00000000-0000-0000-0000-000000217b00', 'office@x217.test', 'Office', 'agency_admin', 'active');
DO $$
DECLARE v_id uuid;
BEGIN
  SELECT id INTO v_id FROM core.instruction_invite WHERE record_id = '00000000-0000-0000-0000-000000217e01' AND status = 'pending';
  ASSERT v_id IS NOT NULL, 'the invitation still waits while the office''s account is not verified';
  UPDATE core.instruction_invite SET remind_at = now() - interval '2 hours', ends_at = now() - interval '1 hour' WHERE id = v_id;
  ASSERT (SELECT count(*) FROM core.fn_instruction_invite_reminders_take() WHERE invite_id = v_id) = 0, 'an office that has started its account is not reminded';
  ASSERT (SELECT count(*) FROM core.fn_instruction_invites_end_take() WHERE invite_id = v_id) = 0, 'nor is its invitation ended: the wait is Meesam''s';
  ASSERT (SELECT status = 'pending' FROM core.instruction_invite WHERE id = v_id), 'it still waits';
END $$;
\echo ALL 0217 TESTS PASSED
ROLLBACK;
