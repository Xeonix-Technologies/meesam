-- Tests for migration 0197: the UAE's profile says a mark has one number; no other registry's does.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT bool_and((p.rules #>> '{numbers,one_number}')::boolean) FROM registry.registry_profile p JOIN registry.registry g ON g.id = p.registry_id WHERE g.code = 'AE'), 'every UAE profile says one number';
  ASSERT NOT EXISTS (SELECT 1 FROM registry.registry_profile p JOIN registry.registry g ON g.id = p.registry_id WHERE g.code <> 'AE' AND p.rules #>> '{numbers,one_number}' = 'true'), 'no other registry was changed';
  ASSERT NOT EXISTS (SELECT 1 FROM core.record r JOIN registry.registry g ON g.id = r.registry_id WHERE g.code = 'AE' AND r.application_no IS NOT NULL AND jsonb_typeof(r.warnings) = 'array' AND r.warnings @> '[{"code": "missing_for_stage", "field": "registration_no"}]'::jsonb), 'no UAE record keeps the note';
END $$;
ROLLBACK;
\echo ALL 0197 TESTS PASSED
