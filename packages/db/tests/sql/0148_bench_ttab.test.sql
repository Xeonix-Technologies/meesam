-- Tests for migration 0148: the US board's decisions as a second public set, each row with its own answer.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t148.lead', platform.fn_staff_invite('lead@x148.test', 'Lead 148', 'watch_lead')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email = 'lead@x148.test';
DELETE FROM platform.job WHERE kind = 'watch.bench_import';
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t148.lead'), true);
DO $$ DECLARE refused integer := 0; BEGIN
  PERFORM watch.fn_bench_import_request('ttab');
  BEGIN PERFORM watch.fn_bench_import_request('other'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  ASSERT refused = 1, 'only known sets';
END $$;
RESET ROLE;
DO $$ BEGIN ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.bench_import' AND payload ->> 'set' = 'ttab') = 1, 'the load is the worker''s'; END $$;
SET LOCAL ROLE meesam_worker;
DO $$ DECLARE n integer; BEGIN
  n := watch.fn_bench_import_rows('ttab', '[{"ref": "91000001", "a": {"en": "ZEBRAFOX"}, "b": {"en": "ZEBRA FOX"}, "expected": "alert"},
                                          {"ref": "91000002", "a": {"en": "BLUE LANTERN"}, "b": {"en": "RED KITE"}, "expected": "no_alert"},
                                          {"ref": "91000003", "a": {"en": "X"}, "b": {"en": "Y"}, "expected": "maybe"}]');
  ASSERT n = 2, 'an unknown answer is left out: ' || n;
  ASSERT (SELECT expected FROM watch.bench_pair WHERE source = 'ttab' AND ref = '91000002') = 'no_alert', 'each row''s own answer';
  ASSERT watch.fn_bench_import_rows('cmad', '[{"ref": "c1", "a": {"en": "A1"}, "b": {"en": "B1"}}]') = 1, 'the Brazilian rows still default to should alert';
  ASSERT (SELECT expected FROM watch.bench_pair WHERE source = 'cmad' AND ref = 'c1') = 'alert', 'default';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0148 TESTS PASSED
