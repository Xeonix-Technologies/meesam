-- 0242: three readings of a "?" the registry prints inside Arabic text (plan rows 75 and 178).
--   1. Names and mark wordings, a "?" straight after an alef (row 75; Founder, 14 Dec 2026: "Yes it might be"): it may
--      be a lam-alef the registry lost, not only the alef's hamza. Read so only where the hamza reading gives a word the
--      registry never prints whole and the lam-alef reading gives one it prints at least twice.
--   2. Goods, a word wrapped in "?" on both sides that ends in an alef ("?تابيوكا?", "?بيتزا?"; row 178, third kind):
--      the lost marks are read as before (0185, 0232); only the alef at the word's end had held them back.
--   3. Goods, one "?" between two words the registry prints whole, with no space ("خدمات?التصميم", 438851, issue 312,
--      page 322, where the "?" ends a printed line; row 178, first and second kinds): read as the two words.
-- Readings 1 and 3 stay proposals until a source bears them out ("no source, no correction", 0176). Reading 2 is the
-- lost-marks reading the Founder ruled on 8 and 19 Dec 2026, applied to one more shape of the same print. The print is
-- never rewritten. Lines already stored that these rules touch are read again; a reading a person typed or a source
-- bore out is left as it is (fn_print_fix_mark keeps it).
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_print_read(p_text text, p_issue_id uuid, p_latin text, p_latin_wide text, OUT reading text, OUT how text, OUT whole boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text; c record; v text; v_total bigint; v_first text; v_c1 bigint; v_c2 bigint; v_word boolean := false; v_latin boolean := false; v_known boolean := false; v_else boolean := false; v_kinds integer;
BEGIN
  -- a "?" straight after an alef: its hamza (step 1), or a lam-alef the registry lost ("ا?مارات" for "الامارات"; Founder,
  -- 14 Dec 2026: "Yes it might be"). The lam-alef is read only where the hamza reading gives a word the registry never
  -- prints whole and the lam-alef reading gives one it prints at least twice; either way a reading is a proposal until
  -- a source bears it out (0176).
  reading := p_text;
  FOR w IN SELECT DISTINCT x.m[1] FROM regexp_matches(p_text, '([ء-يٱ-ۓ?�]*ا[?�][ء-يٱ-ۓ?�]*)', 'g') AS x(m) LOOP
    CONTINUE WHEN char_length(w) - char_length(translate(w, '?�', '')) <> 1 OR w !~ 'ا[?�][ء-يٱ-ۓ]{2}';
    SELECT COALESCE(sum(k.n), 0) INTO v_c1 FROM watch.print_vocab k
     WHERE k.word = ANY (ARRAY[regexp_replace(w, 'ا[?�]', 'ا'), regexp_replace(w, 'ا[?�]', 'أ'), regexp_replace(w, 'ا[?�]', 'إ'), regexp_replace(w, 'ا[?�]', 'آ')]);
    CONTINUE WHEN v_c1 > 0;
    v_first := NULL;
    SELECT k.word, k.n INTO v_first, v_c2 FROM watch.print_vocab k
     WHERE k.word = ANY (ARRAY[regexp_replace(w, 'ا[?�]', 'الا'), regexp_replace(w, 'ا[?�]', 'الأ'), regexp_replace(w, 'ا[?�]', 'الإ'), regexp_replace(w, 'ا[?�]', 'الآ')])
     ORDER BY k.n DESC, k.word LIMIT 1;
    IF v_first IS NOT NULL AND v_c2 >= 2 THEN reading := replace(reading, w, v_first); v_else := true; END IF;
  END LOOP;
  reading := watch.fn_print_step1(reading);
  -- a hamza on its seat between an alef and a ya ("كهرباي?يات", "الغذاي?ية"): "ائي"
  reading := regexp_replace(reading, 'اي[?�]ي', 'ائي', 'g');
  -- the name as the entry itself prints it in Latin letters, word beside word (0173)
  v := watch.fn_print_latin_phrase(reading, p_latin_wide);
  IF v IS DISTINCT FROM reading THEN reading := v; v_latin := true; END IF;
  FOR w IN SELECT DISTINCT x.m[1] FROM regexp_matches(reading, '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)', 'g') AS x(m) WHERE x.m[1] ~ '[ء-يٱ-ۓ]' LOOP
    SELECT k.reading INTO v FROM watch.print_word k WHERE k.damaged = w;
    IF FOUND THEN reading := replace(reading, w, v); v_known := true; CONTINUE; END IF;
    -- letters of a company form with the stops lost between them ("ذ?م?م")
    IF w ~ '^[ء-يٱ-ۓ]([?�][ء-يٱ-ۓ]){2,}$' THEN reading := replace(reading, w, translate(w, '?�', '..')); v_known := true; CONTINUE; END IF;
    v := watch.fn_print_latin_letter(w, p_latin);
    IF v IS NOT NULL THEN
      reading := replace(reading, w, v); v_latin := true;
      INSERT INTO watch.print_word (damaged, reading, how) VALUES (w, v, 'latin') ON CONFLICT (damaged) DO NOTHING;
      CONTINUE;
    END IF;
    -- a word of two or three signs is not read from other words: "?ي" would become whichever short word the issue prints most
    CONTINUE WHEN char_length(w) < 4;
    v_total := 0; v_first := NULL; v_c1 := NULL; v_c2 := NULL;
    FOR c IN
      WITH texts AS (
        SELECT unnest(ARRAY[m.mark_text ->> 'ar', m.applicant_name, m.agent_name, m.extraction ->> 'goods']) AS t
          FROM watch.published_mark m WHERE m.issue_id = p_issue_id),
      words AS (SELECT (regexp_matches(watch.fn_print_step1(t), '[ء-يٱ-ۓ]+', 'g'))[1] AS word FROM texts WHERE t IS NOT NULL)
      SELECT mode() WITHIN GROUP (ORDER BY word) AS spelling, count(*) AS n
        FROM words WHERE word ~ ('^' || regexp_replace(w, '[?�]', '[ء-يٱ-ۓ]{1,2}', 'g') || '$')
       GROUP BY translate(word, 'أإآٱ', 'اااا') ORDER BY count(*) DESC
    LOOP
      v_total := v_total + c.n;
      IF v_first IS NULL THEN v_first := c.spelling; v_c1 := c.n; ELSIF v_c2 IS NULL THEN v_c2 := c.n; END IF;
    END LOOP;
    IF v_first IS NOT NULL AND v_c1 * 5 >= v_total * 4 AND (v_c2 IS NULL OR v_c1 >= v_c2 * 3) THEN
      reading := replace(reading, w, v_first); v_word := true; CONTINUE;
    END IF;
    -- wider (0171): the signs a registry is known to lose, tried in the "?", against the words it printed whole in any bulletin
    CONTINUE WHEN char_length(w) - char_length(translate(w, '?�', '')) > 3;
    v_total := 0; v_first := NULL; v_c1 := NULL; v_c2 := NULL; v_kinds := 0;
    FOR c IN
      SELECT k.word, k.n FROM watch.print_vocab k WHERE k.word = ANY (watch.fn_print_vocab_cands(w))
       ORDER BY k.n DESC, k.word LIMIT 20
    LOOP
      v_total := v_total + c.n; v_kinds := v_kinds + 1;
      IF v_first IS NULL THEN v_first := c.word; v_c1 := c.n; ELSIF v_c2 IS NULL THEN v_c2 := c.n; END IF;
    END LOOP;
    IF v_first IS NOT NULL AND ((v_kinds = 1 AND (v_c1 >= 2 OR char_length(w) >= 5)) OR (v_kinds > 1 AND v_c1 * 5 >= v_total * 4 AND v_c1 >= v_c2 * 3)) THEN
      reading := replace(reading, w, v_first); v_else := true;
    END IF;
  END LOOP;
  whole := NOT watch.fn_print_damaged(reading);
  how := CASE WHEN v_latin THEN 'latin' WHEN v_word THEN 'same_word' WHEN v_else THEN 'elsewhere' WHEN v_known THEN 'known' WHEN reading IS DISTINCT FROM p_text THEN 'rule' END;
END $$;

CREATE OR REPLACE FUNCTION watch.fn_print_goods_marks(p_goods text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE v text := p_goods; d record; core text; v_lead boolean; v_trail boolean; v_new text; c_end constant text := E'\x01';
BEGIN
  IF p_goods IS NULL OR p_goods !~ '[?�]' THEN RETURN p_goods; END IF;
  -- a "?" against a bracket is a lost mark
  v := regexp_replace(v, '([)\]])[?�]', '\1' || c_end, 'g');
  v := regexp_replace(v, '([(\[])[?�](?=[ء-يٱ-ۓ])', '\1', 'g');
  -- each word with a "?" at its start, at its end, or straight after its "و"
  FOR d IN SELECT z.w FROM (SELECT DISTINCT (regexp_matches(v, '[ء-يٱ-ۓ?�]+', 'g'))[1] AS w) z
            WHERE z.w ~ '^[?�]|[?�]$|^و[?�]' AND z.w ~ '[ء-يٱ-ۓ]{3}' ORDER BY char_length(z.w) DESC, z.w LOOP
    core := d.w;
    v_trail := core ~ '[^اأإآ?�][?�]+$'                      -- not after an alef: that "?" may be a hamza or a lam-alef
            OR core ~ '^و?[?�]+[ء-يٱ-ۓ]+[اأإآ][?�]+$';          -- unless the word is wrapped in "?" on both sides ("?بيتزا?", 0242)
    IF v_trail THEN core := regexp_replace(core, '[?�]+$', ''); END IF;      -- one "?" or several together (0232)
    v_lead := core ~ '^و?[?�]+[ء-يٱ-ۓ]';
    IF v_lead THEN core := regexp_replace(core, '^(و?)[?�]+', '\1'); END IF;
    CONTINUE WHEN NOT (v_lead OR v_trail) OR core ~ '[?�]' OR char_length(core) < 3;
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = core OR (core ~ '^و.{3,}' AND k.word = substr(core, 2)));
    v_new := core || CASE WHEN v_trail THEN c_end ELSE '' END;
    v := regexp_replace(v, '(^|[^ء-يٱ-ۓ?�])' || regexp_replace(d.w, '([?])', '[?]', 'g') || '(?![ء-يٱ-ۓ?�])', '\1' || v_new, 'g');
  END LOOP;
  -- the end of a wrapped term: nothing where a separator, a bracket or the end follows; else the missing comma
  v := regexp_replace(v, c_end || '(?=\s*([؛،,;.)\]]|$))', '', 'g');
  v := regexp_replace(v, c_end || '\s*', '، ', 'g');
  RETURN v;
END $$;

-- Two words printed whole with one "?" between them: the two words with a space, or NULL when the text is not that.
-- Not after an alef (that "?" may be its hamza or a lam-alef), and not where one whole word fits the print.
CREATE FUNCTION watch.fn_print_two_words(p_word text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text := translate(p_word, '�', '?'); l text; r text;
BEGIN
  IF w IS NULL OR w !~ '^[ء-يٱ-ۓ]{3,}[?][ء-يٱ-ۓ]{3,}$' THEN RETURN NULL; END IF;
  l := split_part(w, '?', 1); r := split_part(w, '?', 2);
  IF l ~ '[اأإآ]$' THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = l OR (l ~ '^و.{3,}' AND k.word = substr(l, 2))) THEN RETURN NULL; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = r OR (r ~ '^و.{3,}' AND k.word = substr(r, 2))) THEN RETURN NULL; END IF;
  IF EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = ANY (watch.fn_print_vocab_cands(w))) THEN RETURN NULL; END IF;
  RETURN l || ' ' || r;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_two_words(text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION watch.fn_print_fix_mark(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE m watch.published_mark; x record; v_id uuid; v_reading text; v_how text; v_whole boolean; n integer := 0;
        g text; d text; r record; ws text[]; rs text[]; hows text[]; v_lw text;
BEGIN
  SELECT * INTO m FROM watch.published_mark WHERE id = p_mark_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  FOR x IN SELECT * FROM (VALUES ('applicant', m.applicant_name), ('agent', m.agent_name), ('wording', m.mark_text ->> 'ar')) AS t(field, printed)
            WHERE watch.fn_print_damaged(t.printed) LOOP
    -- a reading a person gave for this very print stands, and one a holder called "not right" is not read the same way again
    SELECT p.id INTO v_id FROM watch.print_fix p WHERE p.mark_id = m.id AND p.field = x.field AND p.printed = x.printed
       AND ((p.state = 'accepted' AND p.source IS NOT NULL) OR EXISTS (SELECT 1 FROM watch.print_fix_answer w WHERE w.fix_id = p.id AND w.answer = 'not_right'));
    IF FOUND THEN PERFORM watch.fn_print_fix_apply(v_id); CONTINUE; END IF;
    -- the same print already read by a person (the issue read again gives its marks new ids): that reading is kept
    SELECT p.reading, 'person', true INTO v_reading, v_how, v_whole FROM watch.print_fix p
     WHERE p.printed = x.printed AND p.how = 'person' AND p.state = 'accepted' ORDER BY p.decided_at DESC LIMIT 1;   -- whichever field printed it
    IF NOT FOUND THEN SELECT f.reading, f.how, f.whole INTO v_reading, v_how, v_whole
        FROM watch.fn_print_read(x.printed, m.issue_id,
               concat_ws(' ', m.mark_text ->> 'en', m.applicant_name, m.agent_name, m.extraction ->> 'logo_words', m.extraction ->> 'image_description'),
               concat_ws(' ', m.mark_text ->> 'en', m.applicant_name, m.agent_name, m.extraction ->> 'logo_words', m.extraction ->> 'image_description',
                         m.extraction ->> 'goods', m.extraction ->> 'notes', m.extraction ->> 'applicant_address')) f; END IF;
    INSERT INTO watch.print_fix (mark_id, field, printed, reading, how, state, decided_at)
    VALUES (m.id, x.field, x.printed, v_reading, v_how, CASE WHEN v_whole THEN 'accepted' ELSE 'waiting' END, CASE WHEN v_whole THEN now() END)
    ON CONFLICT (mark_id, field) DO UPDATE SET printed = EXCLUDED.printed, reading = EXCLUDED.reading, how = EXCLUDED.how, state = EXCLUDED.state,
                                               decided_at = EXCLUDED.decided_at, decided_by_user_id = NULL, source = NULL
    RETURNING id INTO v_id;
    PERFORM watch.fn_print_fix_settle(v_id);
    PERFORM watch.fn_print_fix_apply(v_id);
    n := n + 1;
  END LOOP;
  -- the goods and services (0175): its damaged words and their readings, word for word; never the same-issue search
  g := watch.fn_print_goods_separators(m.extraction ->> 'goods');     -- a "?" at a whole word's edge is a lost comma (0177)
  IF watch.fn_print_damaged(g) THEN
    ws := '{}'; rs := '{}'; hows := '{}';
    FOR d IN SELECT DISTINCT y.w FROM (SELECT (regexp_matches(g, '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)', 'g'))[1] AS w) y WHERE y.w ~ '[ء-يٱ-ۓ]' ORDER BY y.w LIMIT 200 LOOP
      -- a word of the lists first, written as the lists write it (0184); else the rules as before
      -- two words the registry prints whole with one "?" between them and no space ("خدمات?التصميم", 438851, issue 312,
      -- page 322: the "?" stands at the end of a printed line): read as the two words, never as one (0242)
      v_lw := watch.fn_print_two_words(d);
      IF v_lw IS NOT NULL THEN ws := ws || d; rs := rs || v_lw; hows := hows || 'rule'::text; CONTINUE; END IF;
      v_lw := watch.fn_goods_word_from_list(d, g);
      IF v_lw IS NOT NULL THEN ws := ws || d; rs := rs || v_lw; hows := hows || 'known'::text;
      ELSE
        SELECT * INTO r FROM watch.fn_print_read(d, NULL, NULL, NULL);
        ws := ws || d; rs := rs || r.reading; hows := hows || COALESCE(r.how, '');
      END IF;
    END LOOP;
    SELECT p.id INTO v_id FROM watch.print_fix p WHERE p.mark_id = m.id AND p.field = 'goods' AND p.printed = array_to_string(ws, ' ')
       AND ((p.state = 'accepted' AND p.source IS NOT NULL) OR EXISTS (SELECT 1 FROM watch.print_fix_answer w WHERE w.fix_id = p.id AND w.answer = 'not_right'));
    IF FOUND THEN PERFORM watch.fn_print_fix_apply(v_id);
    ELSE
      v_reading := array_to_string(rs, ' '); v_whole := NOT watch.fn_print_damaged(v_reading);
      v_how := CASE WHEN 'elsewhere' = ANY (hows) THEN 'elsewhere' WHEN 'known' = ANY (hows) THEN 'known' WHEN 'rule' = ANY (hows) THEN 'rule' END;
      INSERT INTO watch.print_fix (mark_id, field, printed, reading, how, state, decided_at)
      VALUES (m.id, 'goods', array_to_string(ws, ' '), v_reading, v_how, CASE WHEN v_whole THEN 'accepted' ELSE 'waiting' END, CASE WHEN v_whole THEN now() END)
      ON CONFLICT (mark_id, field) DO UPDATE SET printed = EXCLUDED.printed, reading = EXCLUDED.reading, how = EXCLUDED.how, state = EXCLUDED.state,
                                                 decided_at = EXCLUDED.decided_at, decided_by_user_id = NULL, source = NULL
      RETURNING id INTO v_id;
      PERFORM watch.fn_print_fix_settle(v_id);
      PERFORM watch.fn_print_fix_apply(v_id);
    END IF;
    n := n + 1;
  ELSIF watch.fn_print_damaged(m.extraction ->> 'goods') THEN
    -- only commas were lost: no word to correct, nobody to ask; the text with its commas is kept beside the print
    DELETE FROM watch.print_fix p WHERE p.mark_id = m.id AND p.field = 'goods' AND p.state IN ('waiting', 'proposed');
    UPDATE watch.published_mark pm SET goods_read = g WHERE pm.id = m.id AND pm.goods_read IS DISTINCT FROM g;
  END IF;
  RETURN n;
END $$;

-- the lines already stored that these rules touch are read again
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p
            WHERE NOT (p.state = 'accepted' AND p.source IS NOT NULL)
              AND ((p.field <> 'goods' AND p.printed ~ 'ا[?�][ء-يٱ-ۓ]{2}')
                OR (p.field = 'goods' AND (p.printed ~ '[ء-يٱ-ۓ]{3}[?�][ء-يٱ-ۓ]{3}' OR p.printed ~ '[?�][ء-يٱ-ۓ]+[اأإآ][?�]'))) LOOP
    PERFORM watch.fn_print_fix_mark(x.mark_id);
  END LOOP;
END $$;

COMMIT;
