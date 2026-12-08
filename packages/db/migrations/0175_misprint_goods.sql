-- 0175 — A "?" inside an Arabic word: the goods and services too (Founder, 8 Dec 2026: "Add the goods and services,
-- we have the full list in both English and Arabic")
-- The goods of a published mark (extraction.goods) are read like its names, with three differences that their
-- length calls for:
--   * the line holds the damaged words only, each once, and their readings word for word; the whole text as read
--     is kept beside the print (published_mark.goods_read), which is never rewritten;
--   * words are read by the rules, as read before, and from the words printed whole (watch.print_vocab), never by
--     the search through the same issue, which is too slow for a text of hundreds of words;
--   * the words printed whole now include the Arabic of the list of goods and services (registry.nice_term) and
--     the goods the registry printed whole in the last 200 days of bulletins, kept up as marks are read.
-- The words printed whole are now looked up by the candidates a damaged word can become, not by a search of the
-- whole table. The holder of the number is asked about the goods' reading like any other (0169).
BEGIN;

ALTER TABLE watch.published_mark ADD COLUMN goods_read text NULL;
COMMENT ON COLUMN watch.published_mark.goods_read IS 'Meesam''s reading of extraction.goods where the registry printed "?" inside its words (0175); NULL otherwise. The print is never rewritten.';
ALTER TABLE watch.print_fix DROP CONSTRAINT print_fix_field_check;
ALTER TABLE watch.print_fix ADD CONSTRAINT print_fix_field_check CHECK (field IN ('applicant', 'agent', 'wording', 'goods'));

-- the list of goods and services, and the goods printed whole of late
INSERT INTO watch.print_vocab (word, n)
SELECT y.word, count(*)::int FROM (SELECT (regexp_matches(t.term ->> 'ar', '[ء-يٱ-ۓ]+', 'g'))[1] AS word FROM registry.nice_term t WHERE t.term ->> 'ar' IS NOT NULL) y
 WHERE char_length(y.word) >= 3 GROUP BY y.word
ON CONFLICT (word) DO UPDATE SET n = watch.print_vocab.n + EXCLUDED.n;
INSERT INTO watch.print_vocab (word, n)
SELECT y.word, count(*)::int
  FROM (SELECT (regexp_matches(m.extraction ->> 'goods', '[ء-يٱ-ۓ]+', 'g'))[1] AS word FROM watch.published_mark m
         WHERE m.publication_date >= current_date - 200 AND m.extraction ->> 'goods' IS NOT NULL AND NOT watch.fn_print_damaged(m.extraction ->> 'goods')) y
 WHERE char_length(y.word) >= 3 GROUP BY y.word
ON CONFLICT (word) DO UPDATE SET n = watch.print_vocab.n + EXCLUDED.n;

CREATE OR REPLACE FUNCTION watch.trg_mark_print_vocab() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
BEGIN
  INSERT INTO watch.print_vocab (word, n)
  SELECT y.word, count(*)::int
    FROM (SELECT (regexp_matches(x.t, '[ء-يٱ-ۓ]+', 'g'))[1] AS word
            FROM unnest(ARRAY[NEW.applicant_name, NEW.agent_name, NEW.mark_text ->> 'ar', NEW.extraction ->> 'goods']) AS x(t)
           WHERE x.t IS NOT NULL AND NOT watch.fn_print_damaged(x.t)) y
   WHERE char_length(y.word) >= 3
   GROUP BY y.word ORDER BY y.word
  ON CONFLICT (word) DO UPDATE SET n = watch.print_vocab.n + EXCLUDED.n;
  RETURN NULL;
END $$;

-- What a damaged word can become: each "?" one of the signs known to be lost; "ي?" may also be a "ئ".
CREATE FUNCTION watch.fn_print_vocab_cands(p_word text) RETURNS text[] LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE signs text[] := string_to_array(watch.fn_print_lost_signs(), '|'); cur text[]; nxt text[]; c text; s text; p integer; w text := translate(p_word, '�', '?');
BEGIN
  IF w IS NULL OR char_length(w) - char_length(replace(w, '?', '')) NOT BETWEEN 1 AND 3 THEN RETURN '{}'; END IF;
  cur := ARRAY[w];
  IF w ~ 'ي[?]' THEN cur := cur || regexp_replace(w, 'ي[?]', 'ئ', 'g'); END IF;
  LOOP
    nxt := '{}';
    FOREACH c IN ARRAY cur LOOP
      p := strpos(c, '?');
      IF p = 0 THEN nxt := nxt || c;
      ELSE FOREACH s IN ARRAY signs LOOP nxt := nxt || (left(c, p - 1) || s || substr(c, p + 1)); END LOOP; END IF;
    END LOOP;
    cur := nxt;
    EXIT WHEN NOT EXISTS (SELECT 1 FROM unnest(cur) u WHERE strpos(u, '?') > 0);
  END LOOP;
  RETURN cur;
END $$;

CREATE OR REPLACE FUNCTION watch.fn_print_read(p_text text, p_issue_id uuid, p_latin text, p_latin_wide text, OUT reading text, OUT how text, OUT whole boolean)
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



CREATE OR REPLACE FUNCTION watch.fn_print_fix_apply(p_fix_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE f watch.print_fix; m watch.published_mark; v text; a record; v_id uuid; v_past boolean; pa text[]; pb text[]; k record;
BEGIN
  SELECT * INTO f FROM watch.print_fix WHERE id = p_fix_id;
  IF NOT FOUND THEN RETURN; END IF;
  v := CASE WHEN f.state = 'accepted' THEN f.reading END;
  IF f.field = 'applicant' THEN UPDATE watch.published_mark SET applicant_read = v WHERE id = f.mark_id AND applicant_read IS DISTINCT FROM v;
  ELSIF f.field = 'agent' THEN UPDATE watch.published_mark SET agent_read = v WHERE id = f.mark_id AND agent_read IS DISTINCT FROM v;
  ELSIF f.field = 'goods' THEN
    -- the line holds the damaged words and their readings, word for word; the whole text is the print with each word read
    IF v IS NOT NULL THEN
      pa := regexp_split_to_array(f.printed, ' '); pb := regexp_split_to_array(f.reading, ' ');
      SELECT x.extraction ->> 'goods' INTO v FROM watch.published_mark x WHERE x.id = f.mark_id;
      IF cardinality(pa) = cardinality(pb) THEN
        FOR k IN SELECT pa[g] AS d, pb[g] AS r FROM generate_subscripts(pa, 1) g ORDER BY char_length(pa[g]) DESC, g LOOP v := replace(v, k.d, k.r); END LOOP;
      ELSE v := NULL; END IF;
    END IF;
    UPDATE watch.published_mark SET goods_read = v WHERE id = f.mark_id AND goods_read IS DISTINCT FROM v;
  ELSE
    UPDATE watch.published_mark x SET wording_read = v WHERE x.id = f.mark_id AND x.wording_read IS DISTINCT FROM v;
    UPDATE watch.published_mark x
       SET (mark_text_norm, phonetic_key) = (SELECT n.norm, n.phonetic FROM watch.fn_normalise_mark(
             CASE WHEN x.wording_read IS NOT NULL THEN jsonb_set(x.mark_text, '{ar}', to_jsonb(x.wording_read)) ELSE x.mark_text END) n)
     WHERE x.id = f.mark_id AND x.mark_text IS NOT NULL;
  END IF;
  IF f.state <> 'accepted' THEN RETURN; END IF;
  SELECT * INTO m FROM watch.published_mark WHERE id = f.mark_id;
  SELECT i.past INTO v_past FROM watch.publication_issue i WHERE i.id = m.issue_id;
  IF m.verify_state = 'ai_extracted' OR core.fn_number_key(m.application_no) IS NULL
     OR (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS NOT TRUE THEN RETURN; END IF;
  FOR a IN
    SELECT DISTINCT ON (v2.account_id) v2.account_id, r.id AS record_id
      FROM core.record r JOIN core.v_record_access v2 ON v2.record_id = r.id AND v2.account_id IS NOT NULL
     WHERE r.registry_id = m.registry_id AND r.removed_at IS NULL
       AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
     ORDER BY v2.account_id, r.created_at
  LOOP
    INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, mark_id, told, mailed_at)
    VALUES (a.record_id, a.account_id, m.registry_id, m.publication_date, 'misprint', core.fn_number_key(m.application_no), m.id, NOT COALESCE(v_past, true),
            CASE WHEN COALESCE(v_past, true) THEN now() END)
    ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO NOTHING RETURNING id INTO v_id;
    IF v_id IS NOT NULL AND NOT COALESCE(v_past, true) THEN
      INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
      VALUES (a.account_id, 'in_app', 'registry_news', a.record_id,
              jsonb_build_object('news_id', v_id, 'part', 'misprint', 'registry_id', m.registry_id, 'publication_date', m.publication_date), 'registry_news:' || v_id);
    END IF;
    v_id := NULL;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION watch.fn_print_fix_mark(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE m watch.published_mark; x record; v_id uuid; v_reading text; v_how text; v_whole boolean; n integer := 0;
        g text; d text; r record; ws text[]; rs text[]; hows text[];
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
  -- the goods and services (0175): its damaged words and their readings, word for word; never the same-issue search
  g := m.extraction ->> 'goods';
  IF watch.fn_print_damaged(g) THEN
    ws := '{}'; rs := '{}'; hows := '{}';
    FOR d IN SELECT DISTINCT y.w FROM (SELECT (regexp_matches(g, '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)', 'g'))[1] AS w) y WHERE y.w ~ '[ء-يٱ-ۓ]' ORDER BY y.w LIMIT 200 LOOP
      SELECT * INTO r FROM watch.fn_print_read(d, NULL, NULL, NULL);
      ws := ws || d; rs := rs || r.reading; hows := hows || COALESCE(r.how, '');
    END LOOP;
    SELECT p.id INTO v_id FROM watch.print_fix p WHERE p.mark_id = m.id AND p.field = 'goods' AND p.printed = array_to_string(ws, ' ')
       AND ((p.how = 'person' AND p.state = 'accepted') OR EXISTS (SELECT 1 FROM watch.print_fix_answer w WHERE w.fix_id = p.id AND w.answer = 'not_right'));
    IF FOUND THEN PERFORM watch.fn_print_fix_apply(v_id);
    ELSE
      v_reading := array_to_string(rs, ' '); v_whole := NOT watch.fn_print_damaged(v_reading);
      v_how := CASE WHEN 'elsewhere' = ANY (hows) THEN 'elsewhere' WHEN 'known' = ANY (hows) THEN 'known' WHEN 'rule' = ANY (hows) THEN 'rule' END;
      INSERT INTO watch.print_fix (mark_id, field, printed, reading, how, state, decided_at)
      VALUES (m.id, 'goods', array_to_string(ws, ' '), v_reading, v_how, CASE WHEN v_whole THEN 'accepted' ELSE 'waiting' END, CASE WHEN v_whole THEN now() END)
      ON CONFLICT (mark_id, field) DO UPDATE SET printed = EXCLUDED.printed, reading = EXCLUDED.reading, how = EXCLUDED.how, state = EXCLUDED.state,
                                                 decided_at = EXCLUDED.decided_at, decided_by_user_id = NULL
      RETURNING id INTO v_id;
      PERFORM watch.fn_print_fix_apply(v_id);
    END IF;
    n := n + 1;
  END IF;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION watch.fn_print_fix_set(p_fix_id uuid, p_reading text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v text := btrim(regexp_replace(COALESCE(p_reading, ''), '\s+', ' ', 'g'));
        f watch.print_fix; a text[]; b text[]; i integer; d text; pre text; post text; r text; x record; learnt text[] := '{}';
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF v = '' OR char_length(v) > 600 OR watch.fn_print_damaged(v) THEN RAISE EXCEPTION 'a whole reading is needed' USING ERRCODE = '22023'; END IF;
  -- the goods line holds words only: as many readings as words
  IF EXISTS (SELECT 1 FROM watch.print_fix p WHERE p.id = p_fix_id AND p.field = 'goods'
                AND cardinality(regexp_split_to_array(p.printed, ' ')) <> cardinality(regexp_split_to_array(v, ' '))) THEN
    RAISE EXCEPTION 'one reading for each word' USING ERRCODE = '22023';
  END IF;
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

CREATE OR REPLACE FUNCTION watch.trg_mark_print_fix() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
BEGIN
  IF watch.fn_print_damaged(NEW.applicant_name) OR watch.fn_print_damaged(NEW.agent_name) OR watch.fn_print_damaged(NEW.mark_text ->> 'ar')
     OR watch.fn_print_damaged(NEW.extraction ->> 'goods') THEN
    PERFORM watch.fn_print_fix_mark(NEW.id);
  END IF;
  RETURN NULL;
END $$;
-- goods corrected at verification
CREATE TRIGGER mark_print_fix_goods AFTER UPDATE OF extraction ON watch.published_mark
  FOR EACH ROW WHEN (OLD.extraction ->> 'goods' IS DISTINCT FROM NEW.extraction ->> 'goods') EXECUTE FUNCTION watch.trg_mark_print_fix();

-- what is already stored: every mark whose goods hold a "?" inside an Arabic word
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT id FROM watch.published_mark m WHERE (m.extraction ->> 'goods') ~ '[ء-يٱ-ۓ][?�]|[?�][ء-يٱ-ۓ]' LOOP
    PERFORM watch.fn_print_fix_mark(x.id);
  END LOOP;
END $$;

COMMIT;
