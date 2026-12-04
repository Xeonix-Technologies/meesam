-- Tests for migration 0155: the approved weak-words list, how it is changed, and weak words in the engine.
BEGIN;
SET client_min_messages = warning;
DO $$ DECLARE c jsonb; m record;
BEGIN
  SELECT rules INTO c FROM watch.engine_config ORDER BY version DESC LIMIT 1;
  ASSERT c #> '{weak_words,en}' ? 'Gulf' AND c #> '{weak_words,ar}' ? 'الخليج', 'the approved list is in force: ' || (c -> 'weak_words')::text;
  ASSERT (SELECT count(*) FROM watch.weak_words_change WHERE changed_by IS NULL) >= 1, 'the first list is logged';
  SELECT * INTO m FROM watch.fn_text_match(jsonb_build_object('en', watch.fn_normalise_latin('GULF STAR')), jsonb_build_object('en', watch.fn_normalise_latin('GULF HORIZON')), c);
  ASSERT m.best < 0.6, 'a shared weak word alone does not alert: ' || m.best;
  SELECT * INTO m FROM watch.fn_text_match(jsonb_build_object('en', watch.fn_normalise_latin('GULF STAR')), jsonb_build_object('en', watch.fn_normalise_latin('GULF STARR')), c);
  ASSERT m.best >= 0.8, 'the rest still compared: ' || m.best;
  SELECT * INTO m FROM watch.fn_text_match(jsonb_build_object('en', watch.fn_normalise_latin('MIDDLE EAST PALACE')), jsonb_build_object('en', watch.fn_normalise_latin('MIDDLE EAST GARDEN')), c);
  ASSERT NOT m.reasons @> '[{"code":"shared_first_word"}]', 'each word of an entry of several words is weak: ' || m.reasons::text;
  ASSERT watch.fn_weak_lead_len('gulf sun', ARRAY['gulf']) = 4 AND watch.fn_weak_lead_len('sun gulf', ARRAY['gulf']) = 0, 'leading weak letters';
  ASSERT watch.fn_weak_words_clean(ARRAY[' Gulf ', 'gulf', 'Middle   East', '']) = ARRAY['Gulf', 'Middle East'], 'cleaned: ' || watch.fn_weak_words_clean(ARRAY[' Gulf ', 'gulf', 'Middle   East', ''])::text;
END $$;
SELECT set_config('t155.lead', platform.fn_staff_invite('lead@x155.test', 'Lead OneFiftyFive', 'watch_lead')::text, false);
SELECT set_config('t155.rev', platform.fn_staff_invite('rev@x155.test', 'Reviewer OneFiftyFive', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('lead@x155.test', 'rev@x155.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t155.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_weak_words_set(ARRAY['Gulf'], ARRAY[]::text[], 'x'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer cannot change the list: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t155.lead'), true);
DO $$ DECLARE v0 integer; v1 integer; v2 integer; en text[]; ar text[]; ch record; BEGIN
  SELECT max(version) INTO v0 FROM watch.engine_config;
  SELECT ARRAY(SELECT jsonb_array_elements_text(rules #> '{weak_words,en}')), ARRAY(SELECT jsonb_array_elements_text(rules #> '{weak_words,ar}')) INTO en, ar
    FROM watch.engine_config WHERE version = v0;
  v1 := watch.fn_weak_words_set(en, ar, 'same');
  ASSERT v1 = v0, 'no change, no new version';
  v2 := watch.fn_weak_words_set(array_remove(en, 'Premium') || ARRAY['Star'], ar, 'agents see Star everywhere');
  ASSERT v2 = v0 + 1, 'a change is a new version';
  SELECT * INTO ch FROM watch.weak_words_change WHERE version = v2;
  ASSERT ch.added_en = ARRAY['Star'] AND ch.removed_en = ARRAY['Premium'] AND ch.changed_by = current_setting('t155.lead')::uuid AND ch.note = 'agents see Star everywhere', 'the change is logged: ' || row_to_json(ch)::text;
  ASSERT (SELECT rules ->> 'spelling_alert_min' FROM watch.engine_config WHERE version = v2) = (SELECT rules ->> 'spelling_alert_min' FROM watch.engine_config WHERE version = v0), 'other settings carried over';
END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0155 TESTS PASSED
