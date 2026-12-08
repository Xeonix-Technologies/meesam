-- 0177 — Goods and services: a "?" at the edge of a whole word is a lost comma (Founder ruling 8 Dec 2026)
-- "Yes: in goods, a ? at the start or end of a word is read as a separator when the word without it is one the
-- registry prints whole." UAE 447096 prints "بهاراتي? ?بيتزا? ?خبز? ?دوج? ?سندويشات?": the words are whole, the
-- sign lost between the items is the Arabic comma. Such a "?" is no missing letter: the word is checked against the
-- words the registry itself printed whole (watch.print_vocab), so this stays inside "no source, no correction".
--   * the goods as read carry "،" in its place; the word is not listed as damaged and nobody is asked about it;
--   * a goods text whose only "?" are such commas has no line at all; its text with commas is kept beside the print.
BEGIN;

CREATE FUNCTION watch.fn_print_goods_separators(p_goods text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE v text := p_goods; d record; core text;
BEGIN
  IF p_goods IS NULL OR NOT watch.fn_print_damaged(p_goods) THEN RETURN p_goods; END IF;
  FOR d IN SELECT z.w FROM (SELECT DISTINCT y.w FROM (SELECT (regexp_matches(p_goods, '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)', 'g'))[1] AS w) y
                             WHERE y.w ~ '^[?�]|[?�]$') z ORDER BY char_length(z.w) DESC, z.w LOOP
    core := btrim(d.w, '?�');
    CONTINUE WHEN core ~ '[?�]' OR char_length(core) < 3 OR NOT EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = core);
    v := replace(v, d.w, CASE WHEN d.w ~ '^[?�]' THEN '،' ELSE '' END || core || CASE WHEN d.w ~ '[?�]$' THEN '،' ELSE '' END);
  END LOOP;
  RETURN v;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_goods_separators(text) FROM PUBLIC;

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
      SELECT watch.fn_print_goods_separators(x.extraction ->> 'goods') INTO v FROM watch.published_mark x WHERE x.id = f.mark_id;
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
  IF f.state NOT IN ('accepted', 'proposed') THEN RETURN; END IF;      -- a proposal is put to the holder too (0176)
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
      SELECT * INTO r FROM watch.fn_print_read(d, NULL, NULL, NULL);
      ws := ws || d; rs := rs || r.reading; hows := hows || COALESCE(r.how, '');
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
  FOR x IN SELECT id FROM watch.published_mark m WHERE (m.extraction ->> 'goods') ~ '[ء-يٱ-ۓ][?�]|[?�][ء-يٱ-ۓ]' LOOP
    PERFORM watch.fn_print_fix_mark(x.id);
  END LOOP;
END $$;

COMMIT;
