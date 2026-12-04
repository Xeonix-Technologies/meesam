-- Tests for migration 0156: a pair repeated in one batch is taken once.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE n integer; BEGIN
  n := watch.fn_bench_import_rows('cmad', '[{"ref":"T156/1","a":{"en":"alpha"},"b":{"en":"alfa"},"a_image_key":"bench/cmad/1.png","b_image_key":"bench/cmad/2.png"},
                                           {"ref":"T156/1","a":{"en":"alpha"},"b":{"en":"alfa"},"a_image_key":"bench/cmad/1.png","b_image_key":"bench/cmad/3.png"}]');
  ASSERT n = 1, 'one pair from two repeated lines: ' || n;
  ASSERT (SELECT b_image_key FROM watch.bench_pair WHERE source = 'cmad' AND ref = 'T156/1') = 'bench/cmad/2.png', 'the first line is kept';
END $$;
ROLLBACK;
\echo ALL 0156 TESTS PASSED
