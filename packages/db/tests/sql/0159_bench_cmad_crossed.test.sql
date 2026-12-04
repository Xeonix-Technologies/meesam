-- Tests for migration 0159: crossed Brazilian pairs that should not alert.
BEGIN;
SET client_min_messages = warning;
DELETE FROM watch.bench_pair WHERE source = 'cmad';
INSERT INTO watch.bench_pair (source, ref, a_text, b_text, a_image_key, b_image_key, expected) VALUES
  ('cmad', 'T1/T2', '{"en": "alfa"}', '{"en": "alpha"}', 'bench/cmad/1.png', 'bench/cmad/2.png', 'alert'),
  ('cmad', 'T3/T4', '{"en": "zebra"}', '{"en": "zebro"}', 'bench/cmad/3.png', 'bench/cmad/4.png', 'alert'),
  ('cmad', 'T5/T6', '{"en": "lemon"}', '{}', NULL, NULL, 'alert');
\i packages/db/migrations/0159_bench_cmad_crossed.sql
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM watch.bench_pair WHERE source = 'cmad' AND expected = 'no_alert') = 2, 'two crossed pairs from two refusals with pictures: ' || (SELECT count(*) FROM watch.bench_pair WHERE source = 'cmad' AND expected = 'no_alert');
  ASSERT NOT EXISTS (SELECT 1 FROM watch.bench_pair WHERE expected = 'no_alert' AND source = 'cmad' AND ((a_image_key = 'bench/cmad/1.png' AND b_image_key = 'bench/cmad/2.png') OR (a_image_key = 'bench/cmad/3.png' AND b_image_key = 'bench/cmad/4.png'))), 'never a refusal with its own pair';
END $$;
ROLLBACK;
\echo ALL 0159 TESTS PASSED
