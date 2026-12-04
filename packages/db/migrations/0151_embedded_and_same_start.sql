-- 0151: two more likenesses in the word engine, agreed by the Founder on 4 Dec 2026 after the first Test bench measure (US
-- board decisions: 585 of 875 caught; misses such as CLOUD / CLOUDPOWER, TIVO / TIVOTAPE, NUTRO / NUTRIX):
--   • embedded: a whole mark of at least `embedded_min_letters` letters found inside a longer word of the other, spaces
--     aside (CLOUD in CLOUDPOWER), where it is not already a whole word of it; weight `weights.embedded`;
--   • same start: the same opening letters, spaces aside, at least `same_start_min_letters` letters and at least
--     `same_start_ratio` of the shorter wording (NUTRO / NUTRIX); weight `weights.same_start`.
-- Weak words (0145) give neither. Both are configuration and are switched on in this version with the figures measured on the
-- Test bench (US decisions caught, and false alerts on unrelated real marks paired at random), see docs/README.md.
BEGIN;

INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         jsonb_set((array_agg(rules ORDER BY version DESC))[1], '{weights}', (array_agg(rules ORDER BY version DESC))[1] -> 'weights' || '{"embedded": 0.65, "same_start": 0.62}'::jsonb)
           || '{"embedded_min_letters": 4, "same_start_min_letters": 4, "same_start_ratio": 0.6}'::jsonb
    FROM watch.engine_config;

CREATE OR REPLACE FUNCTION watch.fn_text_match(a jsonb, b jsonb, w jsonb, OUT score_text numeric, OUT score_phonetic numeric, OUT score_cross numeric, OUT best numeric, OUT reasons jsonb)
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE wt jsonb := COALESCE(w -> 'weights', w); sk jsonb := w -> 'skip_words';
        -- weak words (EU common practice CP5), read the way the wordings are (small words and the Arabic article dropped): a word that is not distinctive does not, alone, make two marks alike
        wk_en text[] := ARRAY(SELECT watch.fn_significant(watch.fn_normalise_latin(x), w #> '{skip_words,en}') FROM jsonb_array_elements_text(COALESCE(w #> '{weak_words,en}', '[]'::jsonb)) x);
        wk_ar text[] := ARRAY(SELECT watch.fn_significant(watch.fn_normalise_arabic(x), w #> '{skip_words,ar}', w #>> '{skip_words,ar_prefix}') FROM jsonb_array_elements_text(COALESCE(w #> '{weak_words,ar}', '[]'::jsonb)) x);
        a_en text := watch.fn_significant(watch.fn_strip_entity(a ->> 'en'), sk -> 'en'); a_ar text := watch.fn_significant(watch.fn_strip_entity(a ->> 'ar'), sk -> 'ar', sk ->> 'ar_prefix');
        b_en text := watch.fn_significant(watch.fn_strip_entity(b ->> 'en'), sk -> 'en'); b_ar text := watch.fn_significant(watch.fn_strip_entity(b ->> 'ar'), sk -> 'ar', sk ->> 'ar_prefix');
        ka_en text := watch.fn_phonetic_key(a_en, NULL); ka_ar text := watch.fn_phonetic_key(NULL, a_ar);
        kb_en text := watch.fn_phonetic_key(b_en, NULL); kb_ar text := watch.fn_phonetic_key(NULL, b_ar);
        s_en numeric := watch.fn_sim(a_en, b_en); s_ar numeric := watch.fn_sim(a_ar, b_ar);
        c_en boolean := watch.fn_contained(a_en, b_en); c_ar boolean := watch.fn_contained(a_ar, b_ar);
        wc numeric := COALESCE((wt ->> 'contained')::numeric, 0.85); wp numeric := COALESCE((wt ->> 'phonetic')::numeric, 0.9); wx numeric := COALESCE((wt ->> 'cross_script')::numeric, 0.85);
        wf numeric := (wt ->> 'shared_first_word')::numeric; ws numeric := (wt ->> 'shared_word')::numeric;
        -- a likeness of sound alone alerts only when the sound is at least this close; under it, it is capped (listed, no alert)
        smin numeric := COALESCE((w ->> 'sound_alert_min')::numeric, 0); scap numeric := COALESCE((w ->> 'weak_cap')::numeric, 1); v_sound numeric;
        pmin numeric := COALESCE((w ->> 'spelling_alert_min')::numeric, 0); v_spell numeric;
        -- a whole mark inside a longer word of the other (CLOUD / CLOUDPOWER) and wordings alike at the start (NUTRO / NUTRIX):
        -- both off where their weight is not set (migration 0151)
        wem numeric := (wt ->> 'embedded')::numeric; emin integer := COALESCE((w ->> 'embedded_min_letters')::integer, 4);
        wpf numeric := (wt ->> 'same_start')::numeric; pmin_l integer := COALESCE((w ->> 'same_start_min_letters')::integer, 4); pratio numeric := COALESCE((w ->> 'same_start_ratio')::numeric, 0.6);
        emb numeric; emb_script text; emb_part text; pfx numeric; pfx_script text; pfx_part text; v_short text; v_long text; v_n integer;
        p_en numeric; p_ar numeric; x1 numeric; x2 numeric; r jsonb := '[]'::jsonb; sh numeric; sh_word text; sh_first boolean; sh_script text; z record;
  ok CONSTANT integer := 3;
BEGIN
  -- a wording made only of weak words is not "contained" in another: the shared part is not distinctive (CP5)
  IF c_en AND watch.fn_only_weak(CASE WHEN char_length(a_en) <= char_length(b_en) THEN a_en ELSE b_en END, wk_en) THEN c_en := false; END IF;
  IF c_ar AND watch.fn_only_weak(CASE WHEN char_length(a_ar) <= char_length(b_ar) THEN a_ar ELSE b_ar END, wk_ar) THEN c_ar := false; END IF;
  IF char_length(COALESCE(ka_en, '')) >= ok AND char_length(COALESCE(kb_en, '')) >= ok THEN p_en := watch.fn_sim(ka_en, kb_en); END IF;
  IF char_length(COALESCE(ka_ar, '')) >= ok AND char_length(COALESCE(kb_ar, '')) >= ok THEN p_ar := watch.fn_sim(ka_ar, kb_ar); END IF;
  IF char_length(COALESCE(ka_en, '')) >= ok AND char_length(COALESCE(kb_ar, '')) >= ok THEN x1 := watch.fn_sim(ka_en, kb_ar); END IF;
  IF char_length(COALESCE(ka_ar, '')) >= ok AND char_length(COALESCE(kb_en, '')) >= ok THEN x2 := watch.fn_sim(ka_ar, kb_en); END IF;
  -- a whole word of three letters or more that both marks carry; stronger when it is the first word of both
  IF wf IS NOT NULL OR ws IS NOT NULL THEN
    FOR z IN SELECT * FROM (VALUES ('en', a_en, b_en), ('ar', a_ar, b_ar)) v(script, x, y) WHERE v.x IS NOT NULL AND v.y IS NOT NULL AND v.x <> v.y LOOP
      IF split_part(z.x, ' ', 1) = split_part(z.y, ' ', 1) AND char_length(split_part(z.x, ' ', 1)) >= 3
         AND NOT split_part(z.x, ' ', 1) = ANY (CASE z.script WHEN 'ar' THEN wk_ar ELSE wk_en END) THEN
        IF COALESCE(sh, 0) < COALESCE(wf, 0) THEN sh := wf; sh_word := split_part(z.x, ' ', 1); sh_first := true; sh_script := z.script; END IF;
      ELSIF ws IS NOT NULL AND COALESCE(sh, 0) < ws THEN
        SELECT t INTO sh_word FROM unnest(string_to_array(z.x, ' ')) t WHERE char_length(t) >= 3 AND t = ANY (string_to_array(z.y, ' ')) AND NOT t = ANY (CASE z.script WHEN 'ar' THEN wk_ar ELSE wk_en END) ORDER BY char_length(t) DESC LIMIT 1;
        IF sh_word IS NOT NULL THEN sh := ws; sh_first := false; sh_script := z.script; END IF;
      END IF;
    END LOOP;
  END IF;
  -- a whole mark of at least emin letters inside a longer word of the other, spaces aside (not already a whole word in it)
  IF wem IS NOT NULL THEN
    FOR z IN SELECT * FROM (VALUES ('en', a_en, b_en, c_en), ('ar', a_ar, b_ar, c_ar)) v(script, x, y, c) WHERE v.x IS NOT NULL AND v.y IS NOT NULL AND NOT v.c LOOP
      v_short := replace(CASE WHEN char_length(replace(z.x, ' ', '')) <= char_length(replace(z.y, ' ', '')) THEN z.x ELSE z.y END, ' ', '');
      v_long := replace(CASE WHEN char_length(replace(z.x, ' ', '')) <= char_length(replace(z.y, ' ', '')) THEN z.y ELSE z.x END, ' ', '');
      IF char_length(v_short) >= emin AND v_short <> v_long AND position(v_short IN v_long) > 0
         AND NOT watch.fn_only_weak(CASE WHEN char_length(replace(z.x, ' ', '')) <= char_length(replace(z.y, ' ', '')) THEN z.x ELSE z.y END, CASE z.script WHEN 'ar' THEN wk_ar ELSE wk_en END)
         AND COALESCE(emb, 0) < wem THEN
        emb := wem; emb_script := z.script; emb_part := v_short;
      END IF;
    END LOOP;
  END IF;
  -- the same opening letters, spaces aside: at least pmin_l letters and at least pratio of the shorter wording
  IF wpf IS NOT NULL THEN
    FOR z IN SELECT * FROM (VALUES ('en', a_en, b_en), ('ar', a_ar, b_ar)) v(script, x, y) WHERE v.x IS NOT NULL AND v.y IS NOT NULL AND v.x <> v.y LOOP
      v_short := replace(z.x, ' ', ''); v_long := replace(z.y, ' ', ''); v_n := 0;
      WHILE v_n < least(char_length(v_short), char_length(v_long)) AND substr(v_short, v_n + 1, 1) = substr(v_long, v_n + 1, 1) LOOP v_n := v_n + 1; END LOOP;
      IF v_n >= pmin_l AND v_n::numeric / least(char_length(v_short), char_length(v_long)) >= pratio AND v_short <> v_long
         AND NOT left(v_short, v_n) = ANY (CASE z.script WHEN 'ar' THEN wk_ar ELSE wk_en END) AND COALESCE(pfx, 0) < wpf THEN
        pfx := wpf; pfx_script := z.script; pfx_part := left(v_short, v_n);
      END IF;
    END LOOP;
  END IF;
  -- spelling alone (no shared word, neither wording inside the other): under the least likeness that alerts, it is capped
  v_spell := greatest(s_en, s_ar);
  IF v_spell IS NOT NULL AND v_spell < pmin THEN v_spell := least(v_spell, scap); END IF;
  score_text := greatest(v_spell, CASE WHEN c_en THEN wc END, CASE WHEN c_ar THEN wc END, sh, emb, pfx);
  score_phonetic := greatest(p_en, p_ar);
  score_cross := greatest(x1, x2);
  v_sound := greatest(CASE WHEN score_phonetic IS NULL THEN NULL WHEN score_phonetic >= smin THEN score_phonetic * wp ELSE least(score_phonetic * wp, scap) END,
                      CASE WHEN score_cross IS NULL THEN NULL WHEN score_cross >= smin THEN score_cross * wx ELSE least(score_cross * wx, scap) END);
  best := COALESCE(greatest(score_text, v_sound), 0);
  IF s_en = 1 THEN r := r || '[{"code":"same_text","script":"en"}]'::jsonb; ELSIF s_en >= 0.7 THEN r := r || jsonb_build_array(jsonb_build_object('code', 'similar_text', 'script', 'en', 'score', s_en)); END IF;
  IF s_ar = 1 THEN r := r || '[{"code":"same_text","script":"ar"}]'::jsonb; ELSIF s_ar >= 0.7 THEN r := r || jsonb_build_array(jsonb_build_object('code', 'similar_text', 'script', 'ar', 'score', s_ar)); END IF;
  IF c_en THEN r := r || '[{"code":"contained","script":"en"}]'::jsonb; END IF;
  IF c_ar THEN r := r || '[{"code":"contained","script":"ar"}]'::jsonb; END IF;
  IF sh IS NOT NULL AND NOT (c_en OR c_ar) THEN
    r := r || jsonb_build_array(jsonb_build_object('code', CASE WHEN sh_first THEN 'shared_first_word' ELSE 'shared_word' END, 'script', sh_script, 'word', sh_word));
  END IF;
  IF emb IS NOT NULL AND emb >= COALESCE(sh, 0) THEN r := r || jsonb_build_array(jsonb_build_object('code', 'embedded', 'script', emb_script, 'word', emb_part)); END IF;
  IF pfx IS NOT NULL AND pfx >= greatest(COALESCE(sh, 0), COALESCE(emb, 0)) THEN r := r || jsonb_build_array(jsonb_build_object('code', 'same_start', 'script', pfx_script, 'word', pfx_part)); END IF;
  IF p_en >= 0.8 AND COALESCE(s_en, 0) < 1 THEN r := r || jsonb_build_array(jsonb_build_object('code', 'sounds_alike', 'script', 'en', 'score', p_en)); END IF;
  IF p_ar >= 0.8 AND COALESCE(s_ar, 0) < 1 THEN r := r || jsonb_build_array(jsonb_build_object('code', 'sounds_alike', 'script', 'ar', 'score', p_ar)); END IF;
  IF score_cross >= 0.8 THEN r := r || jsonb_build_array(jsonb_build_object('code', 'sounds_alike_cross', 'score', score_cross)); END IF;
  -- a match is never left without its reason: a weaker likeness says what it rests on
  IF r = '[]'::jsonb AND best > 0 THEN
    IF COALESCE(score_text, 0) >= COALESCE(v_sound, 0) THEN
      r := jsonb_build_array(jsonb_build_object('code', 'similar_text', 'script', CASE WHEN COALESCE(s_ar, 0) > COALESCE(s_en, 0) THEN 'ar' ELSE 'en' END, 'score', greatest(s_en, s_ar)));
    ELSIF COALESCE(score_cross, 0) * wx > COALESCE(score_phonetic, 0) * wp THEN
      r := jsonb_build_array(jsonb_build_object('code', 'sounds_alike_cross', 'score', score_cross, 'weak', true));
    ELSE
      r := jsonb_build_array(jsonb_build_object('code', 'sounds_alike', 'script', CASE WHEN COALESCE(p_ar, 0) > COALESCE(p_en, 0) THEN 'ar' ELSE 'en' END, 'score', score_phonetic, 'weak', true));
    END IF;
  END IF;
  reasons := r;
END $$;

COMMIT;
