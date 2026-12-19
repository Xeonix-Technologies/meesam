-- Tests for migration 0231: the weight of a likeness of meaning is 0.70, so one shared word is Low and a whole meaning Medium.
\set ON_ERROR_STOP on
BEGIN;
DO $$ DECLARE r jsonb; w numeric; med numeric := 60; BEGIN
  SELECT rules INTO r FROM watch.engine_config ORDER BY version DESC LIMIT 1;
  w := (r #>> '{meaning,weight}')::numeric;
  ASSERT w = 0.70, 'the weight in force: ' || COALESCE(w::text, 'none');
  ASSERT r #>> '{meaning,on}' = 'true' AND r ? 'weak_words' AND r ? 'logo_words', 'the other settings are carried';
  ASSERT 80 * w < med, 'one shared word, the first of both (80%), stays under Medium: ' || (80 * w);
  ASSERT 100 * w >= med AND 100 * w < 80, 'a whole meaning reaches Medium and no more: ' || (100 * w);
END $$;
ROLLBACK;
\echo ALL 0231 TESTS PASSED
