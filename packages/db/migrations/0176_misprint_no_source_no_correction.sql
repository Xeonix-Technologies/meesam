-- 0176 — A "?" inside an Arabic word: no source, no correction (Founder rulings 8 Dec 2026)
-- "Each [correction] MUST, not by choice, at the end match what is in the bulletin or the issued certificate."
-- Ruled the same day: (1) the sources are the official list of goods and services, the same text printed whole in a
-- bulletin, and the issued certificate; without one of them nothing is corrected; (2) what Meesam worked out letter
-- by letter (the rules, a word found elsewhere, the Latin spelling) is held as "proposed" until a source or the owner
-- confirms it; (3) the goods are to be read from an uploaded certificate. This replaces the ruling of 7 Dec that a
-- reading is used as soon as it is read.
-- This migration does (2) and the bulletin source of (1):
--   * print_fix.state gains 'proposed' and the line names its source (bulletin, certificate, person, owner);
--   * a reading is in use only when it has a source: the whole name printed whole in a bulletin (then taken as
--     printed there), typed by the watch operations lead or a System Administrator from the page, or confirmed by
--     the owner or agency holding the number; every other reading is a proposal, kept and shown, not used;
--   * the holder is asked about a proposal, and "Yes, that is right" confirms it.
-- The list of goods in Arabic and the certificate as sources follow when the list is loaded and the certificate
-- reader gives the goods; until then a goods reading is a proposal.
BEGIN;

ALTER TABLE watch.print_fix DROP CONSTRAINT print_fix_state_check;
ALTER TABLE watch.print_fix ADD CONSTRAINT print_fix_state_check CHECK (state IN ('accepted', 'proposed', 'waiting'));
ALTER TABLE watch.print_fix ADD COLUMN source text NULL CHECK (source IN ('bulletin', 'certificate', 'list', 'person', 'owner'));
COMMENT ON COLUMN watch.print_fix.source IS 'What bears the reading out (0176): the text printed whole in a bulletin, the certificate, the list of goods and services, a member of staff who read the page, or the holder of the number. NULL: a proposal, or waiting.';

CREATE INDEX published_mark_agent_fold ON watch.published_mark (registry_id, watch.fn_applicant_key(agent_name)) WHERE agent_name IS NOT NULL;

-- The same name printed whole, as an applicant or as an agent, in any bulletin of the registry: as printed there.
CREATE FUNCTION watch.fn_print_whole_source(p_registry_id uuid, p_reading text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE k text := watch.fn_applicant_key(p_reading); v text;
BEGIN
  IF k IS NULL OR watch.fn_print_damaged(p_reading) THEN RETURN NULL; END IF;
  SELECT x.applicant_name INTO v FROM watch.published_mark x
   WHERE x.registry_id = p_registry_id AND watch.fn_applicant_key(COALESCE(x.applicant_read, x.applicant_name)) = k
     AND x.applicant_read IS NULL AND x.applicant_name IS NOT NULL AND NOT watch.fn_print_damaged(x.applicant_name) LIMIT 1;
  IF v IS NOT NULL THEN RETURN v; END IF;
  SELECT x.agent_name INTO v FROM watch.published_mark x
   WHERE x.registry_id = p_registry_id AND watch.fn_applicant_key(x.agent_name) = k AND x.agent_name IS NOT NULL AND NOT watch.fn_print_damaged(x.agent_name) LIMIT 1;
  RETURN v;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_whole_source(uuid, text) FROM PUBLIC;

-- A reading just made: in use if a source bears it out, a proposal otherwise.
CREATE FUNCTION watch.fn_print_fix_settle(p_fix_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE f watch.print_fix; v_registry uuid; src text;
BEGIN
  SELECT * INTO f FROM watch.print_fix WHERE id = p_fix_id;
  IF NOT FOUND OR f.state <> 'accepted' OR f.source IS NOT NULL THEN RETURN; END IF;
  IF f.how = 'person' THEN UPDATE watch.print_fix SET source = 'person' WHERE id = p_fix_id; RETURN; END IF;
  IF f.field IN ('applicant', 'agent') THEN
    SELECT m.registry_id INTO v_registry FROM watch.published_mark m WHERE m.id = f.mark_id;
    src := watch.fn_print_whole_source(v_registry, f.reading);
  END IF;
  IF src IS NOT NULL THEN UPDATE watch.print_fix SET reading = src, source = 'bulletin' WHERE id = p_fix_id;
  ELSE UPDATE watch.print_fix SET state = 'proposed', decided_at = NULL WHERE id = p_fix_id; END IF;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_fix_settle(uuid) FROM PUBLIC;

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
  g := m.extraction ->> 'goods';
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
  UPDATE watch.print_fix SET reading = v, how = 'person', state = 'accepted', source = 'person', decided_by_user_id = v_me, decided_at = now() WHERE id = p_fix_id RETURNING * INTO f;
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

CREATE OR REPLACE FUNCTION watch.fn_record_print_fixes(p_record_id uuid)
RETURNS TABLE (fix_id uuid, field text, printed text, reading text, issue_no text, publication_date date, answer text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT f.id, f.field, f.printed, f.reading, i.issue_no::text, m.publication_date,
         (SELECT a.answer FROM watch.print_fix_answer a WHERE a.fix_id = f.id AND a.account_id = platform.current_account_id())
    FROM core.record r
    JOIN watch.published_mark m ON m.registry_id = r.registry_id AND m.verify_state <> 'ai_extracted'
         AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
    JOIN watch.print_fix f ON f.mark_id = m.id AND f.state IN ('accepted', 'proposed')
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE r.id = p_record_id AND r.removed_at IS NULL AND platform.current_account_id() IS NOT NULL
     AND core.fn_can_access(r.id, platform.current_account_id())
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
   ORDER BY m.publication_date DESC, f.field
$$;

-- The holder's answer: "right" confirms a proposal; "not right" sends it back to the lead and takes it out of use.
CREATE OR REPLACE FUNCTION watch.fn_print_fix_answer(p_record_id uuid, p_fix_id uuid, p_answer text, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id();
BEGIN
  IF p_answer IS NULL OR p_answer NOT IN ('right', 'not_right') THEN RAISE EXCEPTION 'unknown answer' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.fn_record_print_fixes(p_record_id) x WHERE x.fix_id = p_fix_id) THEN RAISE EXCEPTION 'not on this trademark' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO watch.print_fix_answer (fix_id, account_id, answer, note, by_user_id)
  VALUES (p_fix_id, v_account, p_answer, NULLIF(left(btrim(COALESCE(p_note, '')), 600), ''), platform.current_user_id())
  ON CONFLICT (fix_id, account_id) DO UPDATE SET answer = EXCLUDED.answer, note = EXCLUDED.note, by_user_id = EXCLUDED.by_user_id, created_at = now();
  IF p_answer = 'not_right' THEN
    UPDATE watch.print_fix SET state = 'waiting', source = NULL, decided_at = NULL, decided_by_user_id = NULL WHERE id = p_fix_id;
    PERFORM watch.fn_print_fix_apply(p_fix_id);
  ELSE
    UPDATE watch.print_fix SET state = 'accepted', source = 'owner', decided_at = now() WHERE id = p_fix_id AND state = 'proposed';
    IF FOUND THEN PERFORM watch.fn_print_fix_apply(p_fix_id); END IF;
  END IF;
END $$;

-- what is already read: a typed reading has its source; the others are settled by the new rule
UPDATE watch.print_fix SET source = 'person' WHERE how = 'person' AND state = 'accepted';
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT id FROM watch.print_fix WHERE state = 'accepted' AND source IS NULL LOOP
    PERFORM watch.fn_print_fix_settle(x.id);
    PERFORM watch.fn_print_fix_apply(x.id);
  END LOOP;
END $$;

COMMIT;
