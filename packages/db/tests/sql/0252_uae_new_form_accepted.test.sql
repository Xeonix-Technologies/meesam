-- Tests for migration 0252: the UAE source knows MoET's new accepted-marks form, once, beside the old forms.
\set ON_ERROR_STOP on
BEGIN;
DO $$ DECLARE f jsonb; n integer; BEGIN
  SELECT count(*), max(x::text)::jsonb INTO n, f
    FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id, jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') x
   WHERE g.code = 'AE' AND s.stream = 'national_bulletin' AND x ->> 'key' = 'accepted_2026';
  ASSERT n = 1, 'the new form is in the settings once: ' || n;
  ASSERT f ->> 'layout' = 'pairs' AND f ->> 'kind' = 'marks' AND f ->> 'prepare' = 'none', 'it is read as marks, by pairs, from the file as made';
  ASSERT (f -> 'pairs' ->> 'other_from')::numeric > (f -> 'pairs' ->> 'value_from')::numeric, 'the value column has its two edges';
  ASSERT (SELECT count(*) FROM jsonb_array_elements(f -> 'labels') l WHERE l ->> 'field' IN ('mark', 'number', 'filed')) = 3, 'the labels of the wording, the number and the date are there';
  ASSERT (SELECT count(*) FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id, jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') x
           WHERE g.code = 'AE' AND s.stream = 'national_bulletin' AND x ->> 'key' <> 'accepted_2026') >= 12, 'the old forms are still there';
END $$;
ROLLBACK;
\echo ALL 0252 TESTS PASSED
