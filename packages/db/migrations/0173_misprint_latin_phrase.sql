-- 0173 — A "?" inside an Arabic word: the name as the same entry prints it in Latin letters, anywhere on the entry
-- (Founder, 8 Dec 2026: "سي? ايرث تيكنولجيز ليميتد is SAVE EARTH TECHNOLOGIES LIMITED, I found it in the bulletin,
-- and others the same: either in the mark image or in the descriptions".)
-- 0170 looked for a Latin word only in the mark's Latin wording and the names, and only for words of four signs or
-- more. Now also in what the entry says of the picture (extraction.logo_words where the picture's words were read,
-- image_description), and, for a word that has a neighbour, in the goods, the notes and the address as well: the
-- damaged word is read from a Latin word only when the Arabic word beside it fits the Latin word beside that one
-- ("سي?" beside "ايرث" is "save" beside "earth"). That check lets short words be read and keeps a long list of goods
-- from offering a chance fit. Only the entry's own print is used, never another mark's.
BEGIN;

-- An Arabic word as a pattern over Latin letters (the table of 0170), a "?" as the letter looked for.
CREATE FUNCTION watch.fn_print_latin_pat(p_word text, OUT pat text, OUT cons integer) LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE ch text; alt text;
BEGIN
  pat := ''; cons := 0;
  FOREACH ch IN ARRAY regexp_split_to_array(COALESCE(p_word, ''), '') LOOP
    IF ch IN ('?', '�') THEN pat := pat || '(v|p|g|ch)[aeiouy]*';
    ELSIF ch IN ('ا', 'أ', 'إ', 'آ', 'ء', 'ؤ', 'ئ', 'و', 'ي', 'ى', 'ة', 'ه', 'ع', 'ـ') THEN pat := pat || '[aeiouywh]*';
    ELSE
      alt := CASE ch WHEN 'ب' THEN 'b|p' WHEN 'ت' THEN 't' WHEN 'ث' THEN 'th|s|t' WHEN 'ج' THEN 'j|g|dj' WHEN 'ح' THEN 'h' WHEN 'خ' THEN 'kh|k|h|ch'
             WHEN 'د' THEN 'd' WHEN 'ذ' THEN 'th|z|d' WHEN 'ر' THEN 'r' WHEN 'ز' THEN 'z|s' WHEN 'س' THEN 's|c|z' WHEN 'ش' THEN 'sh|ch|sch|ti|ci|s'
             WHEN 'ص' THEN 's|c' WHEN 'ض' THEN 'd' WHEN 'ط' THEN 't' WHEN 'ظ' THEN 'z' WHEN 'غ' THEN 'gh|g' WHEN 'ف' THEN 'f|v|ph'
             WHEN 'ق' THEN 'q|k|c|ck' WHEN 'ك' THEN 'k|c|ck|q|ch' WHEN 'ل' THEN 'l' WHEN 'م' THEN 'm' WHEN 'ن' THEN 'n'
             WHEN 'ڤ' THEN 'v' WHEN 'پ' THEN 'p' WHEN 'گ' THEN 'g' WHEN 'چ' THEN 'ch' END;
      IF alt IS NULL THEN pat := NULL; RETURN; END IF;
      pat := pat || '(?:' || alt || '){1,2}[aeiouy]*'; cons := cons + 1;
    END IF;
  END LOOP;
END $$;

-- Does a whole Arabic word (not damaged, two consonants or more) fit a Latin word?
CREATE FUNCTION watch.fn_print_latin_fits(p_token text, p_latin_word text) RETURNS boolean LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE w text := (regexp_match(COALESCE(p_token, ''), '[ء-يٱ-ۓ]+'))[1]; p record;
BEGIN
  IF w IS NULL OR p_latin_word IS NULL OR watch.fn_print_damaged(p_token) THEN RETURN false; END IF;
  SELECT * INTO p FROM watch.fn_print_latin_pat(w);
  RETURN p.pat IS NOT NULL AND p.cons >= 2 AND p_latin_word ~ ('^' || p.pat || '$');
END $$;

-- The text with each damaged word filled from the Latin word that fits it, where the word beside it fits the Latin
-- word beside that one, and one letter only comes out.
CREATE FUNCTION watch.fn_print_latin_phrase(p_text text, p_latin text) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE a text[]; l text[]; i integer; j integer; d text; pd record; m text[]; hit text[]; ok boolean; v text := p_text;
BEGIN
  IF p_text IS NULL OR p_latin IS NULL OR p_latin !~ '[A-Za-z]{3}' OR NOT watch.fn_print_damaged(p_text) THEN RETURN p_text; END IF;
  a := regexp_split_to_array(btrim(p_text), '\s+');
  SELECT array_agg(replace(t.x, 'x', 'ks') ORDER BY t.o) INTO l FROM regexp_split_to_table(lower(p_latin), '[^a-z]+') WITH ORDINALITY AS t(x, o) WHERE t.x <> '';
  IF l IS NULL THEN RETURN p_text; END IF;
  FOR i IN 1 .. cardinality(a) LOOP
    d := (regexp_match(a[i], '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)'))[1];
    CONTINUE WHEN d IS NULL OR d !~ '[ء-يٱ-ۓ]' OR char_length(d) < 2 OR char_length(d) - char_length(translate(d, '?�', '')) <> 1;
    SELECT * INTO pd FROM watch.fn_print_latin_pat(d);
    CONTINUE WHEN pd.pat IS NULL OR pd.cons < 1;
    hit := '{}';
    FOR j IN 1 .. cardinality(l) LOOP
      m := regexp_match(l[j], '^' || pd.pat || '$');
      CONTINUE WHEN m IS NULL;
      ok := (i < cardinality(a) AND j < cardinality(l) AND watch.fn_print_latin_fits(a[i + 1], l[j + 1]))
         OR (i > 1 AND j > 1 AND watch.fn_print_latin_fits(a[i - 1], l[j - 1]));
      IF ok AND NOT (m[1] = ANY (hit)) THEN hit := hit || m[1]; END IF;
    END LOOP;
    IF cardinality(hit) = 1 THEN
      v := replace(v, d, regexp_replace(d, '[?�]', CASE hit[1] WHEN 'v' THEN 'ڤ' WHEN 'p' THEN 'پ' WHEN 'g' THEN 'گ' ELSE 'چ' END));
    END IF;
  END LOOP;
  RETURN v;
END $$;

DROP FUNCTION watch.fn_print_read(text, uuid, text);
CREATE FUNCTION watch.fn_print_read(p_text text, p_issue_id uuid, p_latin text, p_latin_wide text, OUT reading text, OUT how text, OUT whole boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text; c record; v text; v_total bigint; v_first text; v_c1 bigint; v_c2 bigint; v_word boolean := false; v_latin boolean := false; v_known boolean := false; v_else boolean := false; v_kinds integer;
BEGIN
  reading := watch.fn_print_step1(p_text);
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
      SELECT k.word, k.n FROM watch.print_vocab k
       WHERE k.word ~ ('^' || replace(replace(regexp_replace(regexp_replace(w, 'ي[?�]', 'A', 'g'), '[?�]', 'S', 'g'),
                                                  'A', '(?:ئ|يS)'), 'S', '(?:' || watch.fn_print_lost_signs() || ')') || '$')   -- "ي?" may be a "ئ"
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


REVOKE EXECUTE ON FUNCTION watch.fn_print_read(text, uuid, text, text) FROM PUBLIC;

CREATE OR REPLACE FUNCTION watch.fn_print_fix_mark(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE m watch.published_mark; x record; v_id uuid; v_reading text; v_how text; v_whole boolean; n integer := 0;
BEGIN
  SELECT * INTO m FROM watch.published_mark WHERE id = p_mark_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  FOR x IN SELECT * FROM (VALUES ('applicant', m.applicant_name), ('agent', m.agent_name), ('wording', m.mark_text ->> 'ar')) AS t(field, printed)
            WHERE watch.fn_print_damaged(t.printed) LOOP
    -- a reading a person gave for this very print stands, and one a holder called "not right" is not read the same way again
    SELECT p.id INTO v_id FROM watch.print_fix p WHERE p.mark_id = m.id AND p.field = x.field AND p.printed = x.printed
       AND ((p.how = 'person' AND p.state = 'accepted') OR EXISTS (SELECT 1 FROM watch.print_fix_answer w WHERE w.fix_id = p.id AND w.answer = 'not_right'));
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
                                               decided_at = EXCLUDED.decided_at, decided_by_user_id = NULL
    RETURNING id INTO v_id;
    PERFORM watch.fn_print_fix_apply(v_id);
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;


-- what waits today is read again
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p WHERE p.state = 'waiting' LOOP PERFORM watch.fn_print_fix_mark(x.mark_id); END LOOP;
END $$;

COMMIT;
