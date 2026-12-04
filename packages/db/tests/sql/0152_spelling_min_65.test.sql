-- Tests for migration 0152: the spelling minimum is 65%.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE w jsonb; BEGIN
  SELECT rules INTO w FROM watch.engine_config ORDER BY version DESC LIMIT 1;
  ASSERT (w ->> 'spelling_alert_min')::numeric = 0.65, 'the minimum';
  ASSERT (w #>> '{weights,embedded}') IS NOT NULL AND w ? 'meaning', 'earlier settings carried';
  ASSERT (watch.fn_text_match('{"en": "korvel"}', '{"en": "kostel"}', w)).best >= 0.6, 'a spelling of 67% alerts';
  ASSERT (watch.fn_text_match('{"en": "korvel"}', '{"en": "kostel"}', w || '{"spelling_alert_min": 0.7}')).best < 0.6, 'it did not at 70%';
END $$;
ROLLBACK;
\echo ALL 0152 TESTS PASSED
