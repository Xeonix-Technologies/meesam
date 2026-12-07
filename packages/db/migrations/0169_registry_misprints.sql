-- 0169 — A "?" the registry printed inside an Arabic word: Meesam's reading beside the print (Founder rulings 7 Dec 2026)
-- UAE issue 355 prints "واحات ل?ستثمار", "ا?دارة", "دربو?يكس", "?يرشوال": ten times on five pages of its accepted
-- marks the ministry's system put "?" where it could not print a letter. The Founder: "the ? means a letter that
-- couldn't be identified; we can solve this by comparing the same word in the bulletin". Checked on the file, and
-- approved by him as three steps:
--   1. a "?" straight after an alef is that alef's hamza ("ا?دارة" is "إدارة"): certain enough to read by rule;
--   2. otherwise the same word elsewhere in the same issue, accepted only when one spelling clearly fits (at least
--      four fifths of the words that fit, and three times the next one);
--   3. what remains waits for the watch operations lead or a System Administrator, who types the word.
-- What the registry printed is never rewritten (rule 13): the reading is kept beside it (watch.print_fix, and
-- applicant_read / agent_read / wording_read on the mark) and is what Meesam compares with. And, his ruling the same
-- day: the owner or agency holding that number is told of the misprint and of Meesam's reading, and says whether it
-- is right (watch.print_fix_answer); "not right" sends it back to the lead and the reading is no longer used.
BEGIN;

CREATE FUNCTION watch.fn_print_damaged(p text) RETURNS boolean LANGUAGE sql IMMUTABLE AS $$
  SELECT COALESCE(p ~ '[ء-يٱ-ۓ][?�]|[?�][ء-يٱ-ۓ]', false)
$$;
-- step 1: the hamza of an alef
CREATE FUNCTION watch.fn_print_step1(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT regexp_replace(p, 'ا[?�]', 'ا', 'g')
$$;

CREATE OR REPLACE FUNCTION watch.fn_normalise_arabic(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT trim(regexp_replace(regexp_replace(
           translate(
             regexp_replace(watch.fn_print_step1(p), '[ً-ْٰـ]', '', 'g'),   -- diacritics, superscript alef, tatweel
             'أإآؤئةى', 'اااويهي'),                                       -- hamza forms, taa marbuta, alef maqsura
           '[^؀-ۿ0-9 ]+', ' ', 'g'), ' {2,}', ' ', 'g'))
$$;

ALTER TABLE watch.published_mark ADD COLUMN applicant_read text NULL, ADD COLUMN agent_read text NULL, ADD COLUMN wording_read text NULL;
COMMENT ON COLUMN watch.published_mark.applicant_read IS 'Meesam''s reading of applicant_name where the registry printed "?" inside it (0169); NULL otherwise. The print is never rewritten.';

-- the Arabic wording Meesam compares with is its reading where there is one
CREATE OR REPLACE FUNCTION watch.trg_published_mark_normalise() RETURNS trigger LANGUAGE plpgsql AS $$
DECLARE n record;
BEGIN
  SELECT * INTO n FROM watch.fn_normalise_mark(CASE WHEN NEW.wording_read IS NOT NULL AND NEW.mark_text IS NOT NULL
                                                    THEN jsonb_set(NEW.mark_text, '{ar}', to_jsonb(NEW.wording_read)) ELSE NEW.mark_text END);
  NEW.mark_text_norm := n.norm; NEW.phonetic_key := n.phonetic;
  RETURN NEW;
END $$;

CREATE TABLE watch.print_fix (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  mark_id            uuid NOT NULL,                               -- watch.published_mark.id (partitioned: no foreign key); a line whose mark is gone is shown nowhere
  field              text NOT NULL CHECK (field IN ('applicant', 'agent', 'wording')),
  printed            text NOT NULL,                               -- as the registry printed it
  reading            text NOT NULL,                               -- Meesam's reading; may still hold a "?" while it waits
  how                text NULL CHECK (how IN ('rule', 'same_word', 'person')),
  state              text NOT NULL CHECK (state IN ('accepted', 'waiting')),
  decided_by_user_id uuid NULL REFERENCES core.app_user(id),
  decided_at         timestamptz NULL,
  created_at         timestamptz NOT NULL DEFAULT now(),
  UNIQUE (mark_id, field)
);
CREATE INDEX print_fix_waiting ON watch.print_fix (created_at) WHERE state = 'waiting';
ALTER TABLE watch.print_fix ENABLE ROW LEVEL SECURITY;
CREATE POLICY print_fix_staff ON watch.print_fix FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.print_fix TO meesam_staff, meesam_admin;

CREATE TABLE watch.print_fix_answer (
  fix_id     uuid NOT NULL REFERENCES watch.print_fix(id) ON DELETE CASCADE,
  account_id uuid NOT NULL REFERENCES core.account(id),
  answer     text NOT NULL CHECK (answer IN ('right', 'not_right')),
  note       text NULL,
  by_user_id uuid NULL REFERENCES core.app_user(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (fix_id, account_id)
);
ALTER TABLE watch.print_fix_answer ENABLE ROW LEVEL SECURITY;
CREATE POLICY print_fix_answer_staff ON watch.print_fix_answer FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.print_fix_answer TO meesam_staff, meesam_admin;

-- Steps 1 and 2 on one text of one issue. whole: no "?" is left inside an Arabic word.
CREATE FUNCTION watch.fn_print_read(p_text text, p_issue_id uuid, OUT reading text, OUT how text, OUT whole boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE w text; c record; v_total bigint; v_first text; v_c1 bigint; v_c2 bigint; v_word boolean := false;
BEGIN
  reading := watch.fn_print_step1(p_text);
  FOR w IN SELECT DISTINCT x.m[1] FROM regexp_matches(reading, '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)', 'g') AS x(m) WHERE x.m[1] ~ '[ء-يٱ-ۓ]' LOOP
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
  how := CASE WHEN v_word THEN 'same_word' WHEN reading IS DISTINCT FROM p_text THEN 'rule' END;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_read(text, uuid) FROM PUBLIC;

-- The reading is put to use, or taken out of use; the holders of the number are told once when it is accepted.
CREATE FUNCTION watch.fn_print_fix_apply(p_fix_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE f watch.print_fix; m watch.published_mark; v text; a record; v_id uuid; v_past boolean;
BEGIN
  SELECT * INTO f FROM watch.print_fix WHERE id = p_fix_id;
  IF NOT FOUND THEN RETURN; END IF;
  v := CASE WHEN f.state = 'accepted' THEN f.reading END;
  IF f.field = 'applicant' THEN UPDATE watch.published_mark SET applicant_read = v WHERE id = f.mark_id AND applicant_read IS DISTINCT FROM v;
  ELSIF f.field = 'agent' THEN UPDATE watch.published_mark SET agent_read = v WHERE id = f.mark_id AND agent_read IS DISTINCT FROM v;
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
REVOKE EXECUTE ON FUNCTION watch.fn_print_fix_apply(uuid) FROM PUBLIC;

-- One mark: its applicant, agent and Arabic wording, each where the print holds a "?" inside an Arabic word.
CREATE FUNCTION watch.fn_print_fix_mark(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE m watch.published_mark; x record; v_id uuid; v_reading text; v_how text; v_whole boolean; n integer := 0;
BEGIN
  SELECT * INTO m FROM watch.published_mark WHERE id = p_mark_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  FOR x IN SELECT * FROM (VALUES ('applicant', m.applicant_name), ('agent', m.agent_name), ('wording', m.mark_text ->> 'ar')) AS t(field, printed)
            WHERE watch.fn_print_damaged(t.printed) LOOP
    -- a reading a person gave for this very print stands, and one a holder called "not right" is not read the same way again
    SELECT p.id INTO v_id FROM watch.print_fix p WHERE p.mark_id = m.id AND p.field = x.field AND p.printed = x.printed
       AND (p.how = 'person' OR EXISTS (SELECT 1 FROM watch.print_fix_answer w WHERE w.fix_id = p.id AND w.answer = 'not_right'));
    IF FOUND THEN PERFORM watch.fn_print_fix_apply(v_id); CONTINUE; END IF;
    -- the same print already read by a person (the issue read again gives its marks new ids): that reading is kept
    SELECT p.reading, 'person', true INTO v_reading, v_how, v_whole FROM watch.print_fix p
     WHERE p.field = x.field AND p.printed = x.printed AND p.how = 'person' AND p.state = 'accepted' ORDER BY p.decided_at DESC LIMIT 1;
    IF NOT FOUND THEN SELECT f.reading, f.how, f.whole INTO v_reading, v_how, v_whole FROM watch.fn_print_read(x.printed, m.issue_id) f; END IF;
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
REVOKE EXECUTE ON FUNCTION watch.fn_print_fix_mark(uuid) FROM PUBLIC;

CREATE FUNCTION watch.trg_mark_print_fix() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, core, registry, platform, public, pg_temp AS $$
BEGIN
  IF watch.fn_print_damaged(NEW.applicant_name) OR watch.fn_print_damaged(NEW.agent_name) OR watch.fn_print_damaged(NEW.mark_text ->> 'ar') THEN
    PERFORM watch.fn_print_fix_mark(NEW.id);
  END IF;
  RETURN NULL;
END $$;
-- named to run before mark_same_mark, which compares applicants
CREATE TRIGGER mark_print_fix AFTER INSERT OR UPDATE OF applicant_name, agent_name, mark_text, verify_state ON watch.published_mark
  FOR EACH ROW EXECUTE FUNCTION watch.trg_mark_print_fix();

-- Step 3: the watch operations lead or a System Administrator types the reading (of a waiting one, or to change one).
CREATE FUNCTION watch.fn_print_fix_set(p_fix_id uuid, p_reading text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v text := btrim(regexp_replace(COALESCE(p_reading, ''), '\s+', ' ', 'g'));
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF v = '' OR char_length(v) > 600 OR watch.fn_print_damaged(v) THEN RAISE EXCEPTION 'a whole reading is needed' USING ERRCODE = '22023'; END IF;
  UPDATE watch.print_fix SET reading = v, how = 'person', state = 'accepted', decided_by_user_id = v_me, decided_at = now() WHERE id = p_fix_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'no such line' USING ERRCODE = 'P0002'; END IF;
  DELETE FROM watch.print_fix_answer WHERE fix_id = p_fix_id;      -- a new reading is put to the holders again
  PERFORM watch.fn_print_fix_apply(p_fix_id);
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_fix_set(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_print_fix_set(uuid, text) TO meesam_staff, meesam_admin;

-- The account's side: the misprints in the registry's print of a trademark it holds, with Meesam's reading.
CREATE FUNCTION watch.fn_record_print_fixes(p_record_id uuid)
RETURNS TABLE (fix_id uuid, field text, printed text, reading text, issue_no text, publication_date date, answer text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT f.id, f.field, f.printed, f.reading, i.issue_no::text, m.publication_date,
         (SELECT a.answer FROM watch.print_fix_answer a WHERE a.fix_id = f.id AND a.account_id = platform.current_account_id())
    FROM core.record r
    JOIN watch.published_mark m ON m.registry_id = r.registry_id AND m.verify_state <> 'ai_extracted'
         AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
    JOIN watch.print_fix f ON f.mark_id = m.id AND f.state = 'accepted'
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE r.id = p_record_id AND r.removed_at IS NULL AND platform.current_account_id() IS NOT NULL
     AND core.fn_can_access(r.id, platform.current_account_id())
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
   ORDER BY m.publication_date DESC, f.field
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_record_print_fixes(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_record_print_fixes(uuid) TO meesam_app;

-- The holder says whether Meesam's reading is right. "Not right": back to the lead, and no longer used.
CREATE FUNCTION watch.fn_print_fix_answer(p_record_id uuid, p_fix_id uuid, p_answer text, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE v_account uuid := platform.current_account_id();
BEGIN
  IF p_answer IS NULL OR p_answer NOT IN ('right', 'not_right') THEN RAISE EXCEPTION 'unknown answer' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.fn_record_print_fixes(p_record_id) x WHERE x.fix_id = p_fix_id) THEN RAISE EXCEPTION 'not on this trademark' USING ERRCODE = 'P0002'; END IF;
  INSERT INTO watch.print_fix_answer (fix_id, account_id, answer, note, by_user_id)
  VALUES (p_fix_id, v_account, p_answer, NULLIF(left(btrim(COALESCE(p_note, '')), 600), ''), platform.current_user_id())
  ON CONFLICT (fix_id, account_id) DO UPDATE SET answer = EXCLUDED.answer, note = EXCLUDED.note, by_user_id = EXCLUDED.by_user_id, created_at = now();
  IF p_answer = 'not_right' THEN
    UPDATE watch.print_fix SET state = 'waiting', decided_at = NULL, decided_by_user_id = NULL WHERE id = p_fix_id;
    PERFORM watch.fn_print_fix_apply(p_fix_id);
  END IF;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_fix_answer(uuid, uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_print_fix_answer(uuid, uuid, text, text) TO meesam_app;

-- Comparing applicants (0165): by Meesam's reading where there is one. The rough rule of 0168 ("?" read as "لا") goes:
-- step 1 only, the rest is the reading's.
DROP INDEX watch.published_mark_applicant_fold;
CREATE OR REPLACE FUNCTION watch.fn_applicant_key(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(replace(watch.fn_name_fold(watch.fn_print_step1(p)), ' ', ''), '')
$$;
CREATE INDEX published_mark_applicant_fold ON watch.published_mark (registry_id, watch.fn_applicant_key(COALESCE(applicant_read, applicant_name)))
  WHERE applicant_name IS NOT NULL;

CREATE OR REPLACE FUNCTION watch.fn_same_mark_pairs(p_account_id uuid, p_record_id uuid, p_mark_id uuid)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_id uuid, number_key text, publication_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT DISTINCT ON (m.registry_id, core.fn_number_key(m.application_no))
         r.id, m.id, m.registry_id, core.fn_number_key(m.application_no), m.publication_date
    FROM core.v_record_access v
    JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL
    JOIN watch.published_mark own ON own.registry_id = r.registry_id AND own.verify_state <> 'ai_extracted'
         AND core.fn_number_key(own.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
         AND watch.fn_applicant_key(COALESCE(own.applicant_read, own.applicant_name)) IS NOT NULL
         AND COALESCE(own.mark_text_norm ->> 'en', '') || COALESCE(own.mark_text_norm ->> 'ar', '') <> ''
    JOIN watch.published_mark m ON m.registry_id = own.registry_id AND m.applicant_name IS NOT NULL
         AND watch.fn_applicant_key(COALESCE(m.applicant_read, m.applicant_name)) = watch.fn_applicant_key(COALESCE(own.applicant_read, own.applicant_name))
         AND (watch.fn_wording_key(m.mark_text_norm ->> 'en') = watch.fn_wording_key(own.mark_text_norm ->> 'en')
              OR watch.fn_wording_key(m.mark_text_norm ->> 'ar') = watch.fn_wording_key(own.mark_text_norm ->> 'ar'))
         AND m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
         AND core.fn_number_key(m.application_no) IS DISTINCT FROM core.fn_number_key(own.application_no)
   WHERE v.account_id = p_account_id
     AND (p_record_id IS NULL OR r.id = p_record_id) AND (p_mark_id IS NULL OR m.id = p_mark_id)
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
     AND NOT EXISTS (SELECT 1 FROM watch.same_mark_dismissed d
                      WHERE d.account_id = p_account_id AND d.registry_id = m.registry_id AND d.number_key = core.fn_number_key(m.application_no))
     AND NOT EXISTS (SELECT 1 FROM core.record r2
                      WHERE r2.registry_id = m.registry_id AND r2.removed_at IS NULL
                        AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r2.application_no), core.fn_number_key(r2.registration_no))
                        AND core.fn_can_access(r2.id, p_account_id))
   ORDER BY m.registry_id, core.fn_number_key(m.application_no), m.publication_date DESC, r.created_at
$$;

CREATE OR REPLACE FUNCTION watch.fn_same_mark_tell(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE a record; p record; v_id uuid; n integer := 0;
BEGIN
  IF (SELECT i.past FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id WHERE m.id = p_mark_id) IS NOT FALSE THEN RETURN 0; END IF;
  FOR a IN
    SELECT DISTINCT v.account_id
      FROM watch.published_mark m
      JOIN watch.published_mark own ON own.registry_id = m.registry_id AND own.applicant_name IS NOT NULL
           AND watch.fn_applicant_key(COALESCE(own.applicant_read, own.applicant_name)) = watch.fn_applicant_key(COALESCE(m.applicant_read, m.applicant_name)) AND own.id <> m.id
      JOIN core.record r ON r.registry_id = own.registry_id AND r.removed_at IS NULL
           AND core.fn_number_key(own.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
      JOIN core.v_record_access v ON v.record_id = r.id AND v.account_id IS NOT NULL
     WHERE m.id = p_mark_id AND m.applicant_name IS NOT NULL
  LOOP
    SELECT * INTO p FROM watch.fn_same_mark_pairs(a.account_id, NULL, p_mark_id) LIMIT 1;
    CONTINUE WHEN NOT FOUND;
    INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, mark_id, told)
    VALUES (p.record_id, a.account_id, p.registry_id, p.publication_date, 'same_mark', p.number_key, p.mark_id, true)
    ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NOT NULL THEN
      n := n + 1;
      INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
      VALUES (a.account_id, 'in_app', 'registry_news', p.record_id,
              jsonb_build_object('news_id', v_id, 'part', 'same_mark', 'registry_id', p.registry_id, 'publication_date', p.publication_date), 'registry_news:' || v_id);
    END IF;
    v_id := NULL;
  END LOOP;
  RETURN n;
END $$;

-- what is already stored: wordings compared with the hamza rule, and every mark with a "?" inside an Arabic word read
UPDATE watch.published_mark m
   SET (mark_text_norm, phonetic_key) = (SELECT n.norm, n.phonetic FROM watch.fn_normalise_mark(m.mark_text) n)
 WHERE (m.mark_text ->> 'ar') ~ 'ا[?�]';
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT id FROM watch.published_mark
            WHERE watch.fn_print_damaged(applicant_name) OR watch.fn_print_damaged(agent_name) OR watch.fn_print_damaged(mark_text ->> 'ar') LOOP
    PERFORM watch.fn_print_fix_mark(x.id);
  END LOOP;
END $$;

COMMIT;
