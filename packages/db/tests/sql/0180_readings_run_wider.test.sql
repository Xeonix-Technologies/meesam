-- Tests for migration 0180: both gates are open in the settings in force, and nothing else in them was lost.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE r jsonb; p jsonb; BEGIN
  SELECT rules INTO r FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  ASSERT r #>> '{logo_words,wider}' = 'true' AND r #>> '{meaning,wider}' = 'true', 'both readings may run on every issue';
  ASSERT r #>> '{logo_words,on}' = 'true' AND (r #>> '{logo_words,token_cap}') IS NOT NULL AND (r #>> '{logo_words,per_request}') IS NOT NULL, 'the logo settings are kept: ' || (r -> 'logo_words')::text;
  ASSERT r #>> '{meaning,on}' = 'true' AND (r #>> '{meaning,weight}') IS NOT NULL AND (r #>> '{meaning,token_cap}') IS NOT NULL, 'the meaning settings are kept: ' || (r -> 'meaning')::text;
  SELECT rules INTO p FROM watch.engine_config ORDER BY version DESC OFFSET 1 LIMIT 1;
  ASSERT (r - 'logo_words' - 'meaning') = (p - 'logo_words' - 'meaning'), 'nothing else changed';
END $$;
ROLLBACK;
\echo ALL 0180 TESTS PASSED
