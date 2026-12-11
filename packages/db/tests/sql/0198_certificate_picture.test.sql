-- Tests for migration 0198: the UAE's profile says which pictures of its certificate are the office's own.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE g uuid; r jsonb; BEGIN
  SELECT id INTO g FROM registry.registry WHERE code = 'AE';
  SELECT p.rules INTO r FROM registry.fn_current_profile(g) p;
  ASSERT (r #>> '{certificate,picture,page}')::int = 1, 'the page is named';
  ASSERT jsonb_array_length(r #> '{certificate,picture,skip}') = 4, 'four sizes are passed over';
  ASSERT (r #>> '{numbers,one_number}')::boolean, 'the one-number setting of 0197 is kept';
  ASSERT NOT EXISTS (SELECT 1 FROM registry.registry_profile p JOIN registry.registry x ON x.id = p.registry_id WHERE x.code <> 'AE' AND p.rules ? 'certificate'), 'no other registry was changed';
END $$;
ROLLBACK;
\echo ALL 0198 TESTS PASSED
