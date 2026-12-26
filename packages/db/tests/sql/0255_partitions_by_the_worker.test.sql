-- Tests for migration 0255: the worker's role can make the partitions ahead; the application's role still cannot call the functions.
\set ON_ERROR_STOP on
BEGIN;
DO $$ BEGIN
  ASSERT (SELECT bool_and(prosecdef) FROM pg_proc WHERE oid IN ('platform.ensure_month_partitions(text,text,integer)'::regprocedure,
            'platform.ensure_year_partitions(text,text,integer)'::regprocedure, 'watch.ensure_published_mark_partitions(uuid,integer)'::regprocedure)),
         'the three functions run with their owner''s rights';
  ASSERT NOT has_function_privilege('meesam_app', 'platform.ensure_month_partitions(text,text,integer)', 'EXECUTE'), 'the application''s role may still not call it';
  ASSERT has_function_privilege('meesam_worker', 'platform.ensure_month_partitions(text,text,integer)', 'EXECUTE'), 'the worker''s role may';
END $$;
SET LOCAL ROLE meesam_worker;
SELECT platform.ensure_month_partitions('platform', 'audit_event', 14);
SELECT platform.ensure_month_partitions('platform', 'telemetry_event', 5);
SELECT platform.ensure_year_partitions('watch', 'candidate', 2);
SELECT watch.ensure_published_mark_partitions(id, 2) FROM registry.registry;
RESET ROLE;
DO $$ BEGIN
  ASSERT to_regclass(format('platform.audit_event_%s', to_char(date_trunc('month', current_date) + interval '14 months', 'YYYY_MM'))) IS NOT NULL, 'the worker made a month of the audit record ahead';
  ASSERT to_regclass(format('platform.telemetry_event_%s', to_char(date_trunc('month', current_date) + interval '5 months', 'YYYY_MM'))) IS NOT NULL, 'and a month of telemetry';
END $$;
ROLLBACK;
\echo ALL 0255 TESTS PASSED
