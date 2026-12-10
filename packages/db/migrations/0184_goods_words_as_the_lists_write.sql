-- 0184: a word of the goods printed with a "?" is read as the lists write it (Founder, 10 Dec 2026, three screenshots:
-- the class 9 heading as the ministry writes it, "الأجهزة والأدوات العلمية والبحثية والملاحية …"; the same text in
-- bulletin 312 for 438856, "ا?جهزة وا?دوات العلمية والبحثية والم?حية …"; and Meesam's reading "اجهزة وادوات …").
-- What the print shows: in that text "وأجهزة وأدوات" is printed whole, so its hamza prints; the "?" in "ا?جهزة" is
-- therefore no hamza. It is the lam-alef the registry writes as one sign: "الأجهزة", "والأدوات", "والملاحية",
-- "والإشارة", "آلات", "للأجهزة". The rule "a ? after an alef is its hamza" gave "اجهزة", a wrong word.
-- Now each damaged word of the goods is first looked for among the words of the two lists, with each "?" read
--   A. as a lam-alef (لا، لأ، لإ، لآ);  B. as the hamza of the alef before it;  C. as one of the letters known to be lost;
-- A before B where the same text prints a hamza on an alef whole (then a "?" after an alef cannot be that hamza),
-- B before A otherwise. The word is written as the lists write it. A leading "و" and "ال" are set aside for the
-- search and put back. A word found in no list is read by the rules as before.
-- This changes the reading that is proposed; it does not change when a reading is put in use: an item of a list is
-- corrected (0183), anything else stays a proposal until a source or the holder bears it out.
BEGIN;

CREATE TABLE watch.nice_list_form (
  key  text NOT NULL,
  word text NOT NULL,
  n    integer NOT NULL,
  PRIMARY KEY (key, word)
);
ALTER TABLE watch.nice_list_form ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON watch.nice_list_form FROM PUBLIC;
INSERT INTO watch.nice_list_form (key, word, n)
SELECT watch.fn_normalise_arabic(y.w), y.w, count(*)::int
  FROM (SELECT (regexp_matches(i.ar, '[ء-يٱ-ۓ]+', 'g'))[1] AS w FROM registry.nice_list_item i WHERE i.ar IS NOT NULL) y
 WHERE char_length(y.w) >= 3 AND watch.fn_normalise_arabic(y.w) <> ''
 GROUP BY 1, 2;

CREATE FUNCTION watch.fn_goods_word_from_list(p_word text, p_text text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE k text; stem text; pre text; v_try text[]; v_pats text[]; pat text; n int; v_key text; v_word text; v_whole_hamza boolean;
BEGIN
  IF p_word IS NULL OR p_word !~ '[?�]' OR p_word !~ '[ء-ي]{2}' OR char_length(p_word) > 40 THEN RETURN NULL; END IF;
  k := watch.fn_normalise_arabic(regexp_replace(p_word, '[?�]', '۝', 'g'));
  IF k IS NULL OR k ~ ' ' OR char_length(k) - char_length(replace(k, '۝', '')) > 3 THEN RETURN NULL; END IF;
  v_whole_hamza := COALESCE(p_text, '') ~ '[أإ]';
  -- the word as it stands, then without its "و", then without its "ال" (put back afterwards)
  v_try := ARRAY[k];
  IF k ~ '^و.{4,}' THEN v_try := v_try || substr(k, 2); END IF;
  IF k ~ '^و?ال[^۝].{2,}' THEN v_try := v_try || regexp_replace(k, '^و?ال', ''); END IF;
  FOREACH stem IN ARRAY v_try LOOP
    pre := left(k, char_length(k) - char_length(stem));
    v_pats := CASE WHEN v_whole_hamza
      THEN ARRAY[replace(stem, '۝', 'لا'),
                 replace(replace(stem, 'ا۝', 'ا'), '۝', 'لا'),
                 replace(stem, '۝', '(ي|ء|ءا|ه|ك|ف|ب|ج|و)')]
      ELSE ARRAY[replace(replace(stem, 'ا۝', 'ا'), '۝', 'لا'),
                 replace(stem, '۝', 'لا'),
                 replace(stem, '۝', '(ي|ء|ءا|ه|ك|ف|ب|ج|و)')] END;
    FOREACH pat IN ARRAY v_pats LOOP
      CONTINUE WHEN pat ~ '۝' OR char_length(regexp_replace(pat, '[^ء-ي]', '', 'g')) < 3;
      SELECT count(DISTINCT f.key), min(f.key) INTO n, v_key FROM watch.nice_list_form f WHERE f.key ~ ('^' || pat || '$');
      IF n = 1 THEN
        SELECT f.word INTO v_word FROM watch.nice_list_form f WHERE f.key = v_key ORDER BY f.n DESC, f.word LIMIT 1;
        -- the part set aside is put back as printed ("و", "ال", "وال")
        RETURN CASE WHEN pre = '' THEN v_word ELSE left(p_word, char_length(pre)) || v_word END;
      END IF;
      EXIT WHEN n > 1;      -- two words fit this way of reading: not settled here
    END LOOP;
  END LOOP;
  RETURN NULL;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_goods_word_from_list(text, text) FROM PUBLIC;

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

-- the goods already stored are gone through again
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT m.id FROM watch.published_mark m WHERE m.extraction ->> 'goods' ~ '[?�]' LOOP
    PERFORM watch.fn_print_fix_mark(x.id);
  END LOOP;
END $$;

COMMIT;
