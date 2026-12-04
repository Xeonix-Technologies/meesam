-- Tests for migration 0151: a whole mark inside a longer word, and the same opening letters, as configuration.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE w jsonb; off jsonb; m record; BEGIN
  SELECT rules INTO w FROM watch.engine_config ORDER BY version DESC LIMIT 1;
  ASSERT (w #>> '{weights,embedded}')::numeric = 0.65 AND (w #>> '{weights,same_start}')::numeric = 0.62 AND (w ->> 'same_start_ratio')::numeric = 0.6, 'the settings';
  ASSERT w ? 'meaning' AND w ? 'weak_words', 'earlier settings carried';
  off := jsonb_set(w, '{weights}', (w -> 'weights') - 'embedded' - 'same_start');
  SELECT * INTO m FROM watch.fn_text_match('{"en": "cloud"}', '{"en": "the cloudpower"}', w);
  ASSERT m.best >= 0.6 AND m.reasons @> '[{"code": "embedded", "word": "cloud"}]', 'CLOUD in CLOUDPOWER: ' || m.reasons::text;
  ASSERT (watch.fn_text_match('{"en": "cloud"}', '{"en": "the cloudpower"}', off)).best < 0.6, 'off where the weight is not set';
  SELECT * INTO m FROM watch.fn_text_match('{"en": "nutro"}', '{"en": "nutrix"}', w);
  ASSERT m.best >= 0.6 AND m.reasons @> '[{"code": "same_start"}]', 'NUTRO / NUTRIX: ' || m.reasons::text;
  ASSERT (watch.fn_text_match('{"en": "cat"}', '{"en": "brushcat"}', w)).best < 0.6, 'under four letters: not embedded';
  ASSERT (watch.fn_text_match('{"en": "polaris"}', '{"en": "pomegranate"}', w)).best < 0.6, 'two letters alike at the start: nothing';
  ASSERT (watch.fn_text_match('{"en": "gulf"}', '{"en": "gulfstar"}', jsonb_set(w, '{weak_words,en}', '["gulf"]'))).best < 0.6, 'a weak word inside a longer one: nothing';
  ASSERT (watch.fn_text_match('{"en": "apple"}', '{"en": "apple core"}', w)).reasons @> '[{"code": "contained"}]', 'a whole word stays "contained"';
END $$;
ROLLBACK;
\echo ALL 0151 TESTS PASSED
