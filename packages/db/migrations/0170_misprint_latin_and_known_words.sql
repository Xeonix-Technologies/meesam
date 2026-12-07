-- 0170 — A "?" inside an Arabic word: Meesam works the letter out from the same name in Latin letters, and remembers a word once read
-- (Founder, 7 Dec 2026: "Meesam should know the letter, specially if the name is in another place"). Of the sixty lines
-- waiting on staging most are a letter Arabic print does not have: UAE 392997 prints the applicant "ني?ين انترناشونال"
-- and the mark "Delicado By Niveen", so the "?" is "ڤ". Two more ways of reading, before the same word in the issue:
--   * a word already read (by a person, or from Latin letters) is read the same way wherever it is printed again
--     (watch.print_word; words of four signs or more);
--   * where the entry itself prints a Latin word that fits the Arabic one letter for letter, the "?" is the letter
--     that word has in its place: v "ڤ", p "پ", g "گ", ch "چ"; only when one letter fits.
-- When a person types a reading, its words are remembered and the other waiting lines are read again. The print is
-- never rewritten, and the holder of the number is still asked whether the reading is right (0169).
BEGIN;

CREATE TABLE watch.print_word (
  damaged    text PRIMARY KEY,                -- the word as printed, with its "?"
  reading    text NOT NULL,
  how        text NOT NULL CHECK (how IN ('person', 'latin')),
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE watch.print_word ENABLE ROW LEVEL SECURITY;
CREATE POLICY print_word_staff ON watch.print_word FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.print_word TO meesam_staff, meesam_admin;

ALTER TABLE watch.print_fix DROP CONSTRAINT print_fix_how_check;
ALTER TABLE watch.print_fix ADD CONSTRAINT print_fix_how_check CHECK (how IN ('rule', 'same_word', 'person', 'latin', 'known'));

-- The Arabic word with one "?", against the Latin words printed with it: the letter the fitting word has in that place.
CREATE FUNCTION watch.fn_print_latin_letter(p_word text, p_latin text) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE pat text := '^'; ch text; alt text; t text; m text[]; hit text[] := '{}'; cons integer := 0;
BEGIN
  IF p_word IS NULL OR p_latin IS NULL OR char_length(p_word) < 4 OR char_length(p_word) - char_length(translate(p_word, '?�', '')) <> 1 THEN RETURN NULL; END IF;
  FOREACH ch IN ARRAY regexp_split_to_array(p_word, '') LOOP
    IF ch IN ('?', '�') THEN pat := pat || '(v|p|g|ch)[aeiouy]*';
    ELSIF ch IN ('ا', 'أ', 'إ', 'آ', 'ء', 'ؤ', 'ئ', 'و', 'ي', 'ى', 'ة', 'ه', 'ع', 'ـ') THEN pat := pat || '[aeiouywh]*';
    ELSE
      alt := CASE ch WHEN 'ب' THEN 'b|p' WHEN 'ت' THEN 't' WHEN 'ث' THEN 'th|s|t' WHEN 'ج' THEN 'j|g|dj' WHEN 'ح' THEN 'h' WHEN 'خ' THEN 'kh|k|h|ch'
             WHEN 'د' THEN 'd' WHEN 'ذ' THEN 'th|z|d' WHEN 'ر' THEN 'r' WHEN 'ز' THEN 'z|s' WHEN 'س' THEN 's|c|z' WHEN 'ش' THEN 'sh|ch|sch|ti|ci|s'
             WHEN 'ص' THEN 's|c' WHEN 'ض' THEN 'd' WHEN 'ط' THEN 't' WHEN 'ظ' THEN 'z' WHEN 'غ' THEN 'gh|g' WHEN 'ف' THEN 'f|v|ph'
             WHEN 'ق' THEN 'q|k|c|ck' WHEN 'ك' THEN 'k|c|ck|q|ch' WHEN 'ل' THEN 'l' WHEN 'م' THEN 'm' WHEN 'ن' THEN 'n'
             WHEN 'ڤ' THEN 'v' WHEN 'پ' THEN 'p' WHEN 'گ' THEN 'g' WHEN 'چ' THEN 'ch' END;
      IF alt IS NULL THEN RETURN NULL; END IF;
      pat := pat || '(?:' || alt || '){1,2}[aeiouy]*'; cons := cons + 1;
    END IF;
  END LOOP;
  IF cons < 2 THEN RETURN NULL; END IF;       -- too little to go by
  FOR t IN SELECT DISTINCT replace(x, 'x', 'ks') FROM regexp_split_to_table(lower(p_latin), '[^a-z]+') x WHERE char_length(x) >= 3 LOOP
    m := regexp_match(t, pat || '$');
    IF m IS NOT NULL AND NOT (m[1] = ANY (hit)) THEN hit := hit || m[1]; END IF;
  END LOOP;
  IF cardinality(hit) <> 1 THEN RETURN NULL; END IF;
  RETURN regexp_replace(p_word, '[?�]', CASE hit[1] WHEN 'v' THEN 'ڤ' WHEN 'p' THEN 'پ' WHEN 'g' THEN 'گ' ELSE 'چ' END);
END $$;

-- The reading of one text (0169), now: the rule, a word already read, the Latin letters of the same entry, the same word in the issue.
DROP FUNCTION watch.fn_print_read(text, uuid);
CREATE FUNCTION watch.fn_print_read(p_text text, p_issue_id uuid, p_latin text, OUT reading text, OUT how text, OUT whole boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text; c record; v text; v_total bigint; v_first text; v_c1 bigint; v_c2 bigint; v_word boolean := false; v_latin boolean := false; v_known boolean := false;
BEGIN
  reading := watch.fn_print_step1(p_text);
  FOR w IN SELECT DISTINCT x.m[1] FROM regexp_matches(reading, '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)', 'g') AS x(m) WHERE x.m[1] ~ '[ء-يٱ-ۓ]' LOOP
    SELECT k.reading INTO v FROM watch.print_word k WHERE k.damaged = w;
    IF FOUND THEN reading := replace(reading, w, v); v_known := true; CONTINUE; END IF;
    v := watch.fn_print_latin_letter(w, p_latin);
    IF v IS NOT NULL THEN
      reading := replace(reading, w, v); v_latin := true;
      INSERT INTO watch.print_word (damaged, reading, how) VALUES (w, v, 'latin') ON CONFLICT (damaged) DO NOTHING;
      CONTINUE;
    END IF;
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
      reading := replace(reading, w, v_first); v_word := true;
    END IF;
  END LOOP;
  whole := NOT watch.fn_print_damaged(reading);
  how := CASE WHEN v_latin THEN 'latin' WHEN v_word THEN 'same_word' WHEN v_known THEN 'known' WHEN reading IS DISTINCT FROM p_text THEN 'rule' END;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_read(text, uuid, text) FROM PUBLIC;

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
        FROM watch.fn_print_read(x.printed, m.issue_id, concat_ws(' ', m.mark_text ->> 'en', m.applicant_name, m.agent_name)) f; END IF;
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

-- A person's reading: its words are remembered, and the other waiting lines are read again with them.
CREATE OR REPLACE FUNCTION watch.fn_print_fix_set(p_fix_id uuid, p_reading text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v text := btrim(regexp_replace(COALESCE(p_reading, ''), '\s+', ' ', 'g'));
        f watch.print_fix; a text[]; b text[]; i integer; d text; pre text; post text; r text; x record; learnt text[] := '{}';
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF v = '' OR char_length(v) > 600 OR watch.fn_print_damaged(v) THEN RAISE EXCEPTION 'a whole reading is needed' USING ERRCODE = '22023'; END IF;
  UPDATE watch.print_fix SET reading = v, how = 'person', state = 'accepted', decided_by_user_id = v_me, decided_at = now() WHERE id = p_fix_id RETURNING * INTO f;
  IF NOT FOUND THEN RAISE EXCEPTION 'no such line' USING ERRCODE = 'P0002'; END IF;
  DELETE FROM watch.print_fix_answer WHERE fix_id = p_fix_id;      -- a new reading is put to the holders again
  PERFORM watch.fn_print_fix_apply(p_fix_id);
  -- word for word, where the print and the reading have the same number of words
  a := regexp_split_to_array(btrim(regexp_replace(watch.fn_print_step1(f.printed), '\s+', ' ', 'g')), ' ');
  b := regexp_split_to_array(v, ' ');
  IF cardinality(a) = cardinality(b) THEN
    FOR i IN 1 .. cardinality(a) LOOP
      d := (regexp_match(a[i], '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)'))[1];
      CONTINUE WHEN d IS NULL OR d !~ '[ء-يٱ-ۓ]' OR char_length(d) < 4;
      pre := left(a[i], strpos(a[i], d) - 1); post := substr(a[i], strpos(a[i], d) + char_length(d));
      CONTINUE WHEN left(b[i], char_length(pre)) <> pre OR right(b[i], char_length(post)) <> post OR char_length(b[i]) <= char_length(pre) + char_length(post);
      r := substr(b[i], char_length(pre) + 1, char_length(b[i]) - char_length(pre) - char_length(post));
      CONTINUE WHEN r !~ '^[ء-يٱ-ۓ]+$';
      INSERT INTO watch.print_word (damaged, reading, how) VALUES (d, r, 'person')
      ON CONFLICT (damaged) DO UPDATE SET reading = EXCLUDED.reading, how = 'person', created_at = now();
      learnt := learnt || d;
    END LOOP;
  END IF;
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p WHERE p.state = 'waiting' AND p.id <> p_fix_id
              AND (p.printed = f.printed OR EXISTS (SELECT 1 FROM unnest(learnt) l WHERE strpos(watch.fn_print_step1(p.printed), l) > 0)) LOOP
    PERFORM watch.fn_print_fix_mark(x.mark_id);
  END LOOP;
END $$;

-- what waits today is read again with the Latin letters
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p WHERE p.state = 'waiting' LOOP PERFORM watch.fn_print_fix_mark(x.mark_id); END LOOP;
END $$;

COMMIT;
