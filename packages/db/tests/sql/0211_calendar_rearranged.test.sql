-- Tests for migration 0211: the login's own calendar, and reminder dates in the feed.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-0000000211a0', 'owner_company', '{"en": "Owner"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status, locale) VALUES
  ('00000000-0000-0000-0000-0000000211c0', '00000000-0000-0000-0000-0000000211a0', 'adm@x211.test', 'Adm', 'company_admin', 'active', 'en');
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type) VALUES
  ('00000000-0000-0000-0000-0000000211f1', '00000000-0000-0000-0000-0000000211a0', '{"en": "mine"}', 'word');
INSERT INTO core.record (id, mark_family_id, registry_id, entry_mode, paid_state, mark_text)
  SELECT '00000000-0000-0000-0000-0000000211e1', '00000000-0000-0000-0000-0000000211f1', g.id, 'existing', 'free_loaded', '{"en": "mine"}'::jsonb
    FROM registry.registry g WHERE g.code = 'AE';
UPDATE core.record SET activated_at = now() WHERE id = '00000000-0000-0000-0000-0000000211e1';
DELETE FROM core.timer WHERE record_id = '00000000-0000-0000-0000-0000000211e1';
INSERT INTO core.timer (record_id, family, timer_type, due_date, source, state) VALUES
  ('00000000-0000-0000-0000-0000000211e1', 'statutory', 'expiry', DATE '2035-10-01', 'profile', 'open'),
  ('00000000-0000-0000-0000-0000000211e1', 'reminder', 'renewal_window_reminder_6m', DATE '2035-04-01', 'profile', 'open'),
  ('00000000-0000-0000-0000-0000000211e1', 'reminder', 'renewal_window_reminder_3m', DATE '2035-07-01', 'profile', 'met');

SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-0000000211a0', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-0000000211c0', true);
DO $$
DECLARE bad boolean := false;
BEGIN
  ASSERT (SELECT kind IS NULL AND created_at IS NULL FROM core.fn_calendar_mine()), 'nothing chosen, feed off, to begin with';
  PERFORM core.fn_calendar_kind_set('google');
  ASSERT (SELECT kind = 'google' FROM core.fn_calendar_mine()), 'the choice is kept';
  BEGIN PERFORM core.fn_calendar_kind_set('yahoo'); EXCEPTION WHEN invalid_parameter_value THEN bad := true; END;
  ASSERT bad, 'an unknown calendar is refused';
  PERFORM core.fn_calendar_feed_set(sha256('s211'::bytea));
  ASSERT (SELECT created_at IS NOT NULL AND last_read_at IS NULL FROM core.fn_calendar_mine()), 'feed on, not read yet';
  ASSERT (SELECT count(*) FROM core.fn_calendar_events(sha256('s211'::bytea)) WHERE timer_id IS NOT NULL) = 2, 'the open registry date and the open reminder; a closed reminder is left out';
  ASSERT (SELECT count(*) FROM core.fn_calendar_events(sha256('s211'::bytea)) WHERE timer_type = 'renewal_window_reminder_6m') = 1, 'the reminder is in the feed';
  ASSERT (SELECT last_read_at IS NOT NULL FROM core.fn_calendar_mine()), 'Meesam knows the feed was read';
END $$;
RESET ROLE;
\echo ALL 0211 TESTS PASSED
ROLLBACK;
