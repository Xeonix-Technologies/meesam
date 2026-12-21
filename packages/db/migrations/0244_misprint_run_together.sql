-- 0244: two words a registry printed with no space between them (Founder ruling 21 Dec 2026: "A"; plan row 178).
-- The page of 438851 (issue 312, page 322), opened by the Founder, shows what 0242 had assumed wrongly: the registry
-- printed "؛ ?خدماتالتصميم": the "?" stands in front (the lost mark of 0177), and the two words follow with no space;
-- no "?" stands between them. Reading: where the text between the edge marks is no word the registry prints whole,
-- and exactly one cut gives two words it prints whole at least twice each (three letters or more each), it is read
-- as those two words. Like every reading it is a proposal until a source bears it out; the print is never rewritten.
-- The "?"-between reading of 0242 (fn_print_two_words) is left in place; it rests on no page seen so far.
BEGIN;

CREATE FUNCTION watch.fn_print_run_together(p_word text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text := translate(p_word, '�', '?'); c text; i integer; l text; r text; hits integer := 0; out text;
BEGIN
  IF w IS NULL OR w !~ '^[?]*[ء-يٱ-ۓ]{6,40}[?]*$' OR w !~ '[?]' THEN RETURN NULL; END IF;
  c := btrim(w, '?');
  IF EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = c) THEN RETURN NULL; END IF;
  FOR i IN 3 .. char_length(c) - 3 LOOP
    l := left(c, i); r := substr(c, i + 1);
    IF EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = l AND k.n >= 2)
       AND EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = r AND k.n >= 2) THEN
      hits := hits + 1; out := l || ' ' || r;
    END IF;
  END LOOP;
  RETURN CASE WHEN hits = 1 THEN out END;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_run_together(text) FROM PUBLIC;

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
      -- two words the registry printed with no space between them, a lost mark at one end ("?خدماتالتصميم", 438851,
      -- issue 312, page 322, as the page itself shows): read as the two words (0244; Founder ruling 21 Dec 2026: "A")
      v_lw := watch.fn_print_run_together(d);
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

-- the goods lines already stored that this reading touches are read again
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p
            WHERE p.field = 'goods' AND NOT (p.state = 'accepted' AND p.source IS NOT NULL)
              AND EXISTS (SELECT 1 FROM unnest(string_to_array(p.printed, ' ')) AS t(w) WHERE watch.fn_print_run_together(t.w) IS NOT NULL) LOOP
    PERFORM watch.fn_print_fix_mark(x.mark_id);
  END LOOP;
END $$;

COMMIT;
