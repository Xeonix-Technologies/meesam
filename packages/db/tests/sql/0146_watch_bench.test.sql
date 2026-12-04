-- Tests for migration 0146: the watch's test bench — who adds pairs, loading a public set, a scoring and its summary.
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t146.lead', platform.fn_staff_invite('lead@x146.test', 'Lead 146', 'watch_lead')::text, false);
SELECT set_config('t146.rev', platform.fn_staff_invite('rev@x146.test', 'Rev 146', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x146.test', 'rev@x146.test');
DELETE FROM platform.job WHERE kind IN ('watch.bench_run', 'watch.bench_import');
-- the bench starts empty in this test (later migrations ship pairs; all of it is rolled back at the end)
DELETE FROM watch.bench_pair;

SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t146.rev'), true);
DO $$ DECLARE denied integer := 0; BEGIN
  BEGIN PERFORM watch.fn_bench_add('{"en": "a"}', '{"en": "b"}', 'alert'); EXCEPTION WHEN insufficient_privilege THEN denied := denied + 1; END;
  BEGIN PERFORM watch.fn_bench_import_request('cmad'); EXCEPTION WHEN insufficient_privilege THEN denied := denied + 1; END;
  BEGIN PERFORM watch.fn_bench_run_request(); EXCEPTION WHEN insufficient_privilege THEN denied := denied + 1; END;
  ASSERT denied = 3, 'only the watch operations lead works the bench';
END $$;
SELECT set_config('meesam.user_id', current_setting('t146.lead'), true);
DO $$ DECLARE refused integer := 0; v uuid; BEGIN
  BEGIN PERFORM watch.fn_bench_run_request(); EXCEPTION WHEN null_value_not_allowed THEN refused := refused + 1; END;
  ASSERT refused = 1, 'an empty bench is not scored';
  BEGIN PERFORM watch.fn_bench_add('{"en": " "}', '{"en": "b"}', 'alert'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  BEGIN PERFORM watch.fn_bench_add('{"en": "a"}', '{"en": "b"}', 'maybe'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  ASSERT refused = 3, 'two wordings and an answer';
  PERFORM watch.fn_bench_add('{"en": "Mahindra"}', '{"en": "Mahendra"}', 'alert', 'Supreme Court of India, 2002');
  PERFORM watch.fn_bench_add('{"en": "Surya"}', '{"en": "Bhaskar"}', 'alert', 'both mean sun');
  v := watch.fn_bench_add('{"en": "Blue Lantern"}', '{"en": "Zebrafox"}', 'no_alert');
  ASSERT (SELECT a_norm IS NOT NULL AND b_norm IS NOT NULL FROM watch.bench_pair WHERE id = v), 'the wordings are read the way the watch reads them';
  PERFORM watch.fn_bench_import_request('cmad');
  ASSERT (SELECT count(*) FROM platform.job WHERE kind = 'watch.bench_import') = 1, 'the load is the worker''s';
  BEGIN PERFORM watch.fn_bench_import_request('other'); EXCEPTION WHEN invalid_parameter_value THEN refused := refused + 1; END;
  ASSERT refused = 4, 'only a known public set';
  v := watch.fn_bench_run_request();
  PERFORM set_config('t146.run', v::text, false);
  BEGIN PERFORM watch.fn_bench_run_request(); EXCEPTION WHEN unique_violation THEN refused := refused + 1; END;
  ASSERT refused = 5, 'one scoring at a time';
END $$;
RESET ROLE;

SET LOCAL ROLE meesam_worker;
DO $$ DECLARE n integer; s jsonb; BEGIN
  n := watch.fn_bench_import_rows('cmad', '[{"ref": "900001/900002", "a": {"en": "DOMINO''S PIZZA"}, "b": {"en": "DOMINUS PIZZAS"}, "a_classes": ["43"], "b_classes": ["43", "x"]},
                                         {"ref": "900003/900004", "a": {}, "b": {"en": "ONLY ONE"}}]');
  ASSERT n = 1, 'a pair without both wordings is left out: ' || n;
  ASSERT watch.fn_bench_import_rows('cmad', '[{"ref": "900001/900002", "a": {"en": "x"}, "b": {"en": "y"}}]') = 0, 'loaded once';
  ASSERT (SELECT b_classes FROM watch.bench_pair WHERE ref = '900001/900002') = '{43}', 'classes read';
  s := watch.fn_bench_run_do(current_setting('t146.run')::uuid);
  ASSERT (s -> 'lead:alert' ->> 'pairs')::int = 2 AND (s -> 'lead:no_alert' ->> 'pairs')::int = 1 AND (s -> 'cmad:alert' ->> 'pairs')::int = 1, 'summary per source and answer: ' || s::text;
  ASSERT (s -> 'lead:no_alert' ->> 'alerted')::int = 0, 'unrelated wordings do not alert';
  ASSERT (SELECT band FROM watch.bench_result r JOIN watch.bench_pair p ON p.id = r.pair_id WHERE p.note = 'both mean sun') = 'none', 'a likeness of meaning is not seen by the words engine';
  ASSERT (SELECT status = 'done' AND config IS NOT NULL AND pairs = 4 FROM watch.bench_run WHERE id = current_setting('t146.run')::uuid), 'the run is done with its settings version';
  ASSERT watch.fn_bench_run_do(current_setting('t146.run')::uuid) IS NULL, 'a run is scored once';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0146 TESTS PASSED
