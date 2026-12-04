-- 0155: the weak-words list (EU common practice CP5) approved by the Founder on 4 Dec 2026, and a way to change it.
-- * The list is a setting (engine_config.rules.weak_words); every change is a new engine_config version, never an edit,
--   made only through watch.fn_weak_words_set by the watch operations lead or a System Administrator, and logged in
--   watch.weak_words_change (who, when, what was added and taken out, why).
-- * An entry of several words ("Middle East") counts each of its words as weak.
-- * The same opening letters (0151) no longer count when what the two wordings share at the start is a weak word: the
--   shared letters after the leading weak words must still reach same_start_min_letters ("GULF SUN" / "GULF SAND").
BEGIN;

CREATE TABLE watch.weak_words_change (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  version     integer NOT NULL REFERENCES watch.engine_config (version),
  changed_by  uuid NULL REFERENCES core.app_user (id),
  changed_at  timestamptz NOT NULL DEFAULT now(),
  added_en    text[] NOT NULL DEFAULT '{}', removed_en text[] NOT NULL DEFAULT '{}',
  added_ar    text[] NOT NULL DEFAULT '{}', removed_ar text[] NOT NULL DEFAULT '{}',
  note        text NULL
);
ALTER TABLE watch.weak_words_change ENABLE ROW LEVEL SECURITY;
CREATE POLICY weak_words_change_read ON watch.weak_words_change FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.weak_words_change TO meesam_staff, meesam_admin;

-- the letters (spaces aside) of the leading words of a wording that are weak
CREATE FUNCTION watch.fn_weak_lead_len(p text, p_list text[]) RETURNS integer LANGUAGE plpgsql IMMUTABLE AS $f$
DECLARE n integer := 0; t text;
BEGIN
  IF COALESCE(cardinality(p_list), 0) = 0 OR p IS NULL THEN RETURN 0; END IF;
  FOREACH t IN ARRAY string_to_array(btrim(p), ' ') LOOP
    EXIT WHEN NOT t = ANY (p_list);
    n := n + char_length(t);
  END LOOP;
  RETURN n;
END $f$;

CREATE OR REPLACE FUNCTION watch.fn_text_match(a jsonb, b jsonb, w jsonb, OUT score_text numeric, OUT score_phonetic numeric, OUT score_cross numeric, OUT best numeric, OUT reasons jsonb)
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE wt jsonb := COALESCE(w -> 'weights', w); sk jsonb := w -> 'skip_words';
        -- weak words (EU common practice CP5), read the way the wordings are (small words and the Arabic article dropped): a word that is not distinctive does not, alone, make two marks alike
        wk_en text[] := ARRAY(SELECT t FROM jsonb_array_elements_text(COALESCE(w #> '{weak_words,en}', '[]'::jsonb)) x, unnest(string_to_array(watch.fn_significant(watch.fn_normalise_latin(x), w #> '{skip_words,en}'), ' ')) t WHERE t <> '');
        wk_ar text[] := ARRAY(SELECT t FROM jsonb_array_elements_text(COALESCE(w #> '{weak_words,ar}', '[]'::jsonb)) x, unnest(string_to_array(watch.fn_significant(watch.fn_normalise_arabic(x), w #> '{skip_words,ar}', w #>> '{skip_words,ar_prefix}'), ' ')) t WHERE t <> '');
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
         AND v_n - watch.fn_weak_lead_len(z.x, CASE z.script WHEN 'ar' THEN wk_ar ELSE wk_en END) >= pmin_l AND COALESCE(pfx, 0) < wpf THEN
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

-- one list per script: trimmed, single spaces, no repeats (Latin regardless of case), at most 300 entries of 60 letters
CREATE FUNCTION watch.fn_weak_words_clean(p text[]) RETURNS text[] LANGUAGE sql IMMUTABLE AS $f$
  SELECT COALESCE(array_agg(w ORDER BY lower(w)), '{}') FROM (
    SELECT DISTINCT ON (lower(w)) w FROM (SELECT left(regexp_replace(btrim(x), '\s+', ' ', 'g'), 60) AS w, n FROM unnest(COALESCE(p, '{}')) WITH ORDINALITY u(x, n)) y
     WHERE w <> '' ORDER BY lower(w), n) z   -- of repeats, the first as typed is kept
$f$;

CREATE FUNCTION watch.fn_weak_words_set(p_en text[], p_ar text[], p_note text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $f$
DECLARE v_me uuid := platform.current_user_id(); cur watch.engine_config; v_en text[] := watch.fn_weak_words_clean(p_en); v_ar text[] := watch.fn_weak_words_clean(p_ar);
        o_en text[]; o_ar text[]; v_new integer;
BEGIN
  IF v_me IS NULL OR NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF cardinality(v_en) > 300 OR cardinality(v_ar) > 300 THEN RAISE EXCEPTION 'too many words' USING ERRCODE = '22023'; END IF;
  SELECT * INTO cur FROM watch.engine_config ORDER BY version DESC LIMIT 1 FOR UPDATE;
  o_en := watch.fn_weak_words_clean(ARRAY(SELECT jsonb_array_elements_text(COALESCE(cur.rules #> '{weak_words,en}', '[]'))));
  o_ar := watch.fn_weak_words_clean(ARRAY(SELECT jsonb_array_elements_text(COALESCE(cur.rules #> '{weak_words,ar}', '[]'))));
  IF v_en = o_en AND v_ar = o_ar THEN RETURN cur.version; END IF;   -- nothing changed: no new version
  v_new := cur.version + 1;
  INSERT INTO watch.engine_config (version, engine, rules)
    VALUES (v_new, cur.engine, cur.rules || jsonb_build_object('weak_words', jsonb_build_object('en', to_jsonb(v_en), 'ar', to_jsonb(v_ar))));
  INSERT INTO watch.weak_words_change (version, changed_by, added_en, removed_en, added_ar, removed_ar, note)
    VALUES (v_new, v_me,
            ARRAY(SELECT x FROM unnest(v_en) x WHERE NOT lower(x) = ANY (SELECT lower(y) FROM unnest(o_en) y)),
            ARRAY(SELECT x FROM unnest(o_en) x WHERE NOT lower(x) = ANY (SELECT lower(y) FROM unnest(v_en) y)),
            ARRAY(SELECT x FROM unnest(v_ar) x WHERE NOT x = ANY (o_ar)),
            ARRAY(SELECT x FROM unnest(o_ar) x WHERE NOT x = ANY (v_ar)),
            NULLIF(left(btrim(COALESCE(p_note, '')), 500), ''));
  RETURN v_new;
END $f$;
REVOKE EXECUTE ON FUNCTION watch.fn_weak_words_set(text[], text[], text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_weak_words_set(text[], text[], text) TO meesam_staff;

-- the list approved by the Founder on 4 Dec 2026
INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         (array_agg(rules ORDER BY version DESC))[1] || jsonb_build_object('weak_words', jsonb_build_object(
           'en', to_jsonb(watch.fn_weak_words_clean(ARRAY['Gulf', 'Emirates', 'UAE', 'Dubai', 'Arabia', 'Middle East', 'International', 'Global', 'Group', 'Trading', 'General', 'Holding', 'Company', 'Premium'])),
           'ar', to_jsonb(watch.fn_weak_words_clean(ARRAY['الخليج', 'الإمارات', 'دبي', 'العربية', 'الشرق الأوسط', 'الدولية', 'العالمية', 'مجموعة', 'للتجارة', 'العامة', 'القابضة']))))
    FROM watch.engine_config;
INSERT INTO watch.weak_words_change (version, added_en, added_ar, note)
  SELECT version, ARRAY(SELECT jsonb_array_elements_text(rules #> '{weak_words,en}')), ARRAY(SELECT jsonb_array_elements_text(rules #> '{weak_words,ar}')),
         'The first list, approved by the Founder on 4 Dec 2026.'
    FROM watch.engine_config ORDER BY version DESC LIMIT 1;

COMMIT;
