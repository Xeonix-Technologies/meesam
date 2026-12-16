-- Tests for migration 0220: the Dashboard's two notes at the size of a large portfolio.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
DO $$
BEGIN
  ASSERT EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'core' AND indexname = 'record_registration_key'), 'the registration number has its index';
  ASSERT EXISTS (SELECT 1 FROM pg_class WHERE relname = 'published_mark_registry_application_key'), 'a published mark is found by registry and number';
END $$;
INSERT INTO core.account (id, kind, name, country, verified_at, verification_method, verification_status) VALUES
  ('00000000-0000-0000-0000-000000220a00', 'agency_office', '{"en": "Agency 220"}', 'AE', now(), 'staff', 'verified');
INSERT INTO core.app_user (id, account_id, email, name, role, status) VALUES
  ('00000000-0000-0000-0000-000000220c00', '00000000-0000-0000-0000-000000220a00', 'agent@x220.test', 'Agent', 'agency_admin', 'active');
-- 5,000 trademarks that are not active, as a bulk import leaves them (one family each: a family holds one record per registry)
INSERT INTO core.mark_family (id, owner_account_id, name, mark_type)
  SELECT ('00000000-0000-0000-0220-' || lpad(n::text, 12, '0'))::uuid, '00000000-0000-0000-0000-000000220a00', jsonb_build_object('en', 'Bulk ' || n), 'word' FROM generate_series(1, 5000) n;
INSERT INTO core.record (mark_family_id, registry_id, entry_mode, paid_state, mark_text, application_no, registration_no)
  SELECT ('00000000-0000-0000-0220-' || lpad(n::text, 12, '0'))::uuid, g.id, 'existing', 'free_loaded', jsonb_build_object('en', 'Bulk ' || n), (920000 + n)::text, CASE WHEN n % 5 <> 0 THEN (920000 + n)::text END
    FROM registry.registry g, generate_series(1, 5000) n WHERE g.code = 'AE';
ANALYZE core.record;
SET LOCAL ROLE meesam_app;
SELECT set_config('meesam.account_id', '00000000-0000-0000-0000-000000220a00', true);
SELECT set_config('meesam.user_id', '00000000-0000-0000-0000-000000220c00', true);
DO $$
DECLARE t0 timestamptz := clock_timestamp(); n integer; ms numeric;
BEGIN
  SELECT count(*) INTO n FROM watch.fn_same_mark_others(NULL);
  ms := extract(epoch FROM clock_timestamp() - t0) * 1000;
  RAISE WARNING 'same-mark note with 5,000 trademarks: % ms, % line(s)', round(ms), n;
  ASSERT ms < 4000, 'the same-mark note answers within the Dashboard''s limit with 5,000 trademarks';
  t0 := clock_timestamp();
  SELECT count(*) INTO n FROM watch.fn_agent_marks();
  ms := extract(epoch FROM clock_timestamp() - t0) * 1000;
  RAISE WARNING 'agent-marks note with 5,000 trademarks: % ms, % line(s)', round(ms), n;
  ASSERT ms < 4000, 'the agent-marks note answers within the Dashboard''s limit with 5,000 trademarks';
END $$;
RESET ROLE;
\echo ALL 0220 TESTS PASSED
ROLLBACK;
