-- Tests for migration 0145: weak words (CP5) give no shared-word or contained credit; an empty list changes nothing.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE w jsonb; wk jsonb; a record; b record; BEGIN
  SELECT jsonb_set(rules, '{weak_words}', '{"en": [], "ar": []}') INTO w FROM watch.engine_config ORDER BY version DESC LIMIT 1;   -- the list emptied, to test the mechanism alone
  ASSERT w ? 'weak_words', 'the setting exists (empty at 0145, the approved list from 0155)';
  wk := jsonb_set(w, '{weak_words}', '{"en": ["Gulf", "Trading"], "ar": ["الخليج"]}');
  -- an empty list: as before
  SELECT * INTO a FROM watch.fn_text_match('{"en": "gulf star"}', '{"en": "gulf moon"}', w);
  ASSERT a.reasons @> '[{"code": "shared_first_word"}]', 'without a list the shared first word counts: ' || a.reasons::text;
  -- with the list: the weak shared word alone gives nothing; the whole wording is still compared
  SELECT * INTO b FROM watch.fn_text_match('{"en": "gulf star"}', '{"en": "gulf moon"}', wk);
  ASSERT NOT b.reasons @> '[{"code": "shared_first_word"}]' AND b.best < a.best, 'a weak shared word alone: ' || b.reasons::text || ' ' || b.best;
  SELECT * INTO b FROM watch.fn_text_match('{"en": "gulf"}', '{"en": "gulf horizon"}', wk);
  ASSERT NOT b.reasons @> '[{"code": "contained"}]', 'a weak wording is not contained: ' || b.reasons::text;
  SELECT * INTO b FROM watch.fn_text_match('{"ar": "الخليج الذهبي"}', '{"ar": "الخليج الأزرق"}', wk);
  ASSERT NOT b.reasons @> '[{"code": "shared_first_word"}]', 'the same in Arabic: ' || b.reasons::text;
  -- a distinctive shared word still counts beside a weak one
  SELECT * INTO b FROM watch.fn_text_match('{"en": "gulf zebrafox"}', '{"en": "zebrafox trading"}', wk);
  ASSERT b.best >= 0.6, 'the distinctive word still alerts: ' || b.reasons::text || ' ' || b.best;
  ASSERT watch.fn_only_weak('gulf trading', ARRAY['gulf', 'trading']) AND NOT watch.fn_only_weak('gulf star', ARRAY['gulf']) AND NOT watch.fn_only_weak('gulf', '{}'), 'only weak';
END $$;
ROLLBACK;
\echo ALL 0145 TESTS PASSED
