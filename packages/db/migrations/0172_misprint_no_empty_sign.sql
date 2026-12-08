-- 0172 — A "?" inside an Arabic word: two corrections after the first day of the wider step (0171)
-- On staging the wider step took the waiting lines from 88 to 53. Two things seen in the Founder's screenshots:
--   * "جوم?س" was read as "جومس": the "?" taken for nothing. A lost mark above a letter was the weakest of the
--     alternatives and gave a shorter word that others happened to print; it goes. A "?" is always a letter now.
--   * "كهرباي?يات" still waited where nobody printed the word whole: between an alef and a ya, "ي?" is the hamza on
--     its seat ("ائي"), read by rule like the hamza of an alef.
-- The lines the wider step read, and the waiting ones, are read again.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_print_lost_signs() RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT 'ي|لا|ئ|ؤ|ء|ة|ه|ك|ف|ب|ج|ى'::text
$$;

CREATE OR REPLACE FUNCTION watch.fn_print_read(p_text text, p_issue_id uuid, p_latin text, OUT reading text, OUT how text, OUT whole boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text; c record; v text; v_total bigint; v_first text; v_c1 bigint; v_c2 bigint; v_word boolean := false; v_latin boolean := false; v_known boolean := false; v_else boolean := false; v_kinds integer;
BEGIN
  reading := watch.fn_print_step1(p_text);
  -- a hamza on its seat between an alef and a ya ("كهرباي?يات", "الغذاي?ية"): "ائي"
  reading := regexp_replace(reading, 'اي[?�]ي', 'ائي', 'g');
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


DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p WHERE p.state = 'waiting' OR p.how = 'elsewhere' LOOP PERFORM watch.fn_print_fix_mark(x.mark_id); END LOOP;
END $$;

COMMIT;
