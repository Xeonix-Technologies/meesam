-- Tests for migration 0253: the Arabic goods column of MoET's new form is read from the right; nothing else moved.
\set ON_ERROR_STOP on
BEGIN;
DO $$ DECLARE f jsonb; BEGIN
  SELECT x INTO f FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id, jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') x
   WHERE g.code = 'AE' AND s.stream = 'national_bulletin' AND x ->> 'key' = 'accepted_2026';
  ASSERT (SELECT count(*) FROM jsonb_array_elements(f -> 'pairs' -> 'table' -> 'columns') c WHERE c ->> 'field' = 'goods' AND (c ->> 'rtl')::boolean) = 1, 'the goods column is set from the right';
  ASSERT (SELECT count(*) FROM jsonb_array_elements(f -> 'pairs' -> 'table' -> 'columns') c WHERE c ? 'rtl') = 1, 'and only that column';
  ASSERT jsonb_array_length(f -> 'pairs' -> 'table' -> 'columns') = 3 AND f -> 'pairs' -> 'table' -> 'columns' -> 0 ->> 'field' = 'goods_en', 'the three columns keep their order';
END $$;
ROLLBACK;
\echo ALL 0253 TESTS PASSED
