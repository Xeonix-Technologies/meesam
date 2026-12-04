-- Tests for migration 0150: the US board's sustained decisions as test-bench pairs.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.bench_pair WHERE source = 'ttab') > 800, 'the sustained cases: ' || (SELECT count(*) FROM watch.bench_pair WHERE source = 'ttab');
  ASSERT NOT EXISTS (SELECT 1 FROM watch.bench_pair WHERE source = 'ttab' AND expected <> 'alert'), 'only should-alert pairs';
  ASSERT NOT EXISTS (SELECT 1 FROM watch.bench_pair WHERE source = 'ttab' AND (a_norm IS NULL OR b_norm IS NULL)), 'each read the way the watch reads it';
  ASSERT (SELECT b_text ->> 'en' FROM watch.bench_pair WHERE source = 'ttab' AND ref = '91120549') = 'KIDS INN', 'a known case';
END $$;
ROLLBACK;
\echo ALL 0150 TESTS PASSED
