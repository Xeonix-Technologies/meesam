-- 0171 — A "?" inside an Arabic word, the wider step (Founder, 8 Dec 2026: "Build a wider step")
-- After 0170, 98 lines were read and 88 waited on staging. What waits is mostly a sign the registry's print loses that
-- is not a foreign letter: the "ي" of a Persian or Urdu keyboard ("القانون?ة"), the joined "لا" ("ل?ستشارات",
-- "ب?تفورمس"), the hamza of a "ي" ("كهرباي?يات", "الغذاي?ية"), a "ة" or "ك" of another keyboard. Such a word is
-- printed whole elsewhere, by other applicants, in other issues ("the name is in another place").
--   * watch.print_vocab: the Arabic words the registry printed whole in applicants' and agents' names and in Arabic
--     wordings, of every issue, with how often (never an account's records; names are not kept, only words);
--   * a damaged word is read as the printed word it becomes when each "?" is one of the signs known to be lost
--     (watch.fn_print_lost_signs), when one word fits, or one clearly leads (four fifths, and three times the next);
--   * "ذ?م?م": single letters with the stops lost between them get their stops back;
--   * a word of two or three signs is no longer read from the same word in the issue (0169 allowed it: "?ي" took
--     whichever short word the issue printed most);
--   * a word a person typed is remembered whatever its length ("?ي" typed once as "ڤي" then reads every "سي ?ي").
-- Tried after the rule, a word already read, the Latin spelling and the same word in the issue. The print is never
-- rewritten and the holder of the number is still asked (0169).
BEGIN;

CREATE TABLE watch.print_vocab (
  word text PRIMARY KEY,
  n    integer NOT NULL
);
CREATE INDEX print_vocab_prefix ON watch.print_vocab (word text_pattern_ops);
ALTER TABLE watch.print_vocab ENABLE ROW LEVEL SECURITY;
CREATE POLICY print_vocab_staff ON watch.print_vocab FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.print_vocab TO meesam_staff, meesam_admin;

INSERT INTO watch.print_vocab (word, n)
SELECT y.word, count(*)::int
  FROM (SELECT (regexp_matches(x.t, '[ء-يٱ-ۓ]+', 'g'))[1] AS word
          FROM (SELECT unnest(ARRAY[m.applicant_name, m.agent_name, m.mark_text ->> 'ar']) AS t FROM watch.published_mark m) x
         WHERE x.t IS NOT NULL AND NOT watch.fn_print_damaged(x.t)) y
 WHERE char_length(y.word) >= 3
 GROUP BY y.word;

-- kept up as marks are read
CREATE FUNCTION watch.trg_mark_print_vocab() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
BEGIN
  INSERT INTO watch.print_vocab (word, n)
  SELECT y.word, count(*)::int
    FROM (SELECT (regexp_matches(x.t, '[ء-يٱ-ۓ]+', 'g'))[1] AS word
            FROM unnest(ARRAY[NEW.applicant_name, NEW.agent_name, NEW.mark_text ->> 'ar']) AS x(t)
           WHERE x.t IS NOT NULL AND NOT watch.fn_print_damaged(x.t)) y
   WHERE char_length(y.word) >= 3
   GROUP BY y.word ORDER BY y.word
  ON CONFLICT (word) DO UPDATE SET n = watch.print_vocab.n + EXCLUDED.n;
  RETURN NULL;
END $$;
-- named to run before mark_print_fix
CREATE TRIGGER mark_print_a_vocab AFTER INSERT ON watch.published_mark FOR EACH ROW EXECUTE FUNCTION watch.trg_mark_print_vocab();

-- The signs a registry's print is known to lose, as the alternatives of a pattern: the "ي" and "ك" and "ه" of other
-- keyboards, the joined "لا", a hamza on its seat, "ة", the Arabic letter usually written for a foreign one, or a
-- mark above a letter (nothing).
CREATE FUNCTION watch.fn_print_lost_signs() RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT 'ي|لا|ئ|ؤ|ء|ة|ه|ك|ف|ب|ج|ى|'::text
$$;

ALTER TABLE watch.print_fix DROP CONSTRAINT print_fix_how_check;
ALTER TABLE watch.print_fix ADD CONSTRAINT print_fix_how_check CHECK (how IN ('rule', 'same_word', 'person', 'latin', 'known', 'elsewhere'));

CREATE OR REPLACE FUNCTION watch.fn_print_read(p_text text, p_issue_id uuid, p_latin text, OUT reading text, OUT how text, OUT whole boolean)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text; c record; v text; v_total bigint; v_first text; v_c1 bigint; v_c2 bigint; v_word boolean := false; v_latin boolean := false; v_known boolean := false; v_else boolean := false; v_kinds integer;
BEGIN
  reading := watch.fn_print_step1(p_text);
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
      CONTINUE WHEN d IS NULL OR d !~ '[ء-يٱ-ۓ]' OR char_length(d) < 2;      -- a person's word is remembered whatever its length (0171)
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


-- what waits today is read again
DO $$ DECLARE x record; BEGIN
  -- and what was read from the same word in the issue, for the short words that step no longer reads
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p WHERE p.state = 'waiting' OR p.how = 'same_word' LOOP PERFORM watch.fn_print_fix_mark(x.mark_id); END LOOP;
END $$;

COMMIT;
