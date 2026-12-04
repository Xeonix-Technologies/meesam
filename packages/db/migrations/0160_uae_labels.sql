-- 0160 (Founder, 4 Dec 2026: "since we are building it, let's use it in different ways"): Meesam's own UAE test set,
-- judged by the watch team from what the registry published (never from an account's records, rule 13).
-- * Pairs to judge, drawn from the accepted marks of one registry, of four kinds:
--     words    : a mark against another with the same opening letters, or one at random (all bands, none to Very high)
--     picture  : a mark's picture against its nearest picture in the registry, or one at random
--     meaning  : a mark whose meaning the AI reader gave against another whose meaning shares a word
--     bilingual: a mark's Latin wording against its own Arabic wording (sound-alike, translation, or unrelated)
--   "Alike" / "not alike" become Test bench pairs (source 'uae'); "can't tell" stays out.
-- * Word pairs: from marks printed in both scripts with as many words in each, the Latin word and the Arabic word in
--   the same place, counted over all such marks; a person says sound-alike, translation, or neither. Kept as data:
--   using it in the comparison is a later ruling.
-- * Frequent words: the words printed in most of the registry's marks, beside the weak-words list, to propose additions.
-- Only where the re-use register allows deriving from the registry's publications (may_derive).
BEGIN;

ALTER TABLE watch.bench_pair DROP CONSTRAINT bench_pair_source_check;
ALTER TABLE watch.bench_pair ADD CONSTRAINT bench_pair_source_check CHECK (source IN ('lead', 'cmad', 'ttab', 'ustr', 'uae'));

CREATE TABLE watch.label_pair (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  registry_id uuid NOT NULL REFERENCES registry.registry (id),
  kind        text NOT NULL CHECK (kind IN ('words', 'picture', 'meaning', 'bilingual')),
  a_mark_id   uuid NOT NULL,                     -- watch.published_mark (its key is not the id alone)
  b_mark_id   uuid NOT NULL,
  a_text      jsonb NOT NULL,
  b_text      jsonb NOT NULL,
  engine      jsonb NOT NULL DEFAULT '{}'::jsonb,   -- the watch's own scores when drawn (words, picture), for later study
  answer      text NULL CHECK (answer IN ('alike', 'not_alike', 'unsure', 'sound', 'translation', 'unrelated')),
  answered_by uuid NULL REFERENCES core.app_user (id),
  answered_at timestamptz NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (kind, a_mark_id, b_mark_id)
);
CREATE INDEX label_pair_open ON watch.label_pair (kind, created_at) WHERE answer IS NULL;

CREATE TABLE watch.word_equiv (
  registry_id uuid NOT NULL REFERENCES registry.registry (id),
  latin       text NOT NULL,
  arabic      text NOT NULL,
  marks       integer NOT NULL DEFAULT 0,
  decided     text NULL CHECK (decided IN ('sound', 'translation', 'neither')),
  decided_by  uuid NULL REFERENCES core.app_user (id),
  decided_at  timestamptz NULL,
  PRIMARY KEY (registry_id, latin, arabic)
);

ALTER TABLE watch.label_pair ENABLE ROW LEVEL SECURITY;
ALTER TABLE watch.word_equiv ENABLE ROW LEVEL SECURITY;
CREATE POLICY label_pair_read ON watch.label_pair FOR SELECT TO meesam_staff, meesam_admin USING (true);
CREATE POLICY word_equiv_read ON watch.word_equiv FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.label_pair, watch.word_equiv TO meesam_staff, meesam_admin;
CREATE TRIGGER audit_row AFTER INSERT OR UPDATE OR DELETE ON watch.word_equiv
  FOR EACH ROW WHEN (platform.current_user_id() IS NOT NULL) EXECUTE FUNCTION platform.trg_audit_row();

-- who judges: the watch operations lead and the publication reviewers
CREATE FUNCTION watch.fn_is_labeller() RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, public, pg_temp AS $$
  SELECT platform.current_user_id() IS NOT NULL AND platform.fn_staff_roles(platform.current_user_id()) && ARRAY['watch_lead', 'publication_reviewer']
$$;

-- the registry's accepted marks that may be used (re-use register: derive)
CREATE FUNCTION watch.fn_label_marks(p_registry text) RETURNS SETOF watch.published_mark
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
  SELECT m.* FROM watch.published_mark m JOIN registry.registry g ON g.id = m.registry_id
    JOIN watch.reuse_register u ON u.registry_id = g.id AND u.may_derive IS TRUE
   WHERE g.code = p_registry AND m.verify_state <> 'ai_extracted'
$$;

CREATE FUNCTION watch.fn_label_draw(p_registry text, p_kind text, p_n integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
DECLARE cfg jsonb; th watch.threshold; n integer := 0; k integer := GREATEST(1, LEAST(COALESCE(p_n, 50), 200)); reg uuid;
BEGIN
  IF NOT watch.fn_is_labeller() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO reg FROM registry.registry g JOIN watch.reuse_register u ON u.registry_id = g.id AND u.may_derive IS TRUE WHERE g.code = p_registry;
  IF reg IS NULL THEN RAISE EXCEPTION 'the re-use register does not allow deriving from this registry' USING ERRCODE = '22023'; END IF;
  SELECT rules INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  SELECT * INTO th FROM watch.threshold WHERE scope = 'global' ORDER BY version DESC LIMIT 1;
  IF p_kind = 'words' THEN
    -- a pool of five per pair wanted, half with the same three opening letters, half at random; then as many of each band
    WITH a AS (SELECT * FROM watch.fn_label_marks(p_registry) WHERE mark_text_norm IS NOT NULL AND mark_text_norm <> '{}' ORDER BY random() LIMIT k * 3),
    c AS (
      SELECT a.id AS a_id, b.id AS b_id, a.mark_text AS at, b.mark_text AS bt, a.mark_text_norm AS an, b.mark_text_norm AS bn
        FROM a CROSS JOIN LATERAL (
          (SELECT m.* FROM watch.fn_label_marks(p_registry) m
            WHERE m.id <> a.id AND m.mark_text_norm IS NOT NULL AND m.mark_text_norm <> '{}'
              AND (left(m.mark_text_norm ->> 'en', 3) = left(a.mark_text_norm ->> 'en', 3) OR left(m.mark_text_norm ->> 'ar', 3) = left(a.mark_text_norm ->> 'ar', 3))
              AND m.mark_text_norm IS DISTINCT FROM a.mark_text_norm ORDER BY random() LIMIT 1)
          UNION ALL
          (SELECT m.* FROM watch.fn_label_marks(p_registry) m WHERE m.id <> a.id AND m.mark_text_norm IS NOT NULL AND m.mark_text_norm <> '{}' ORDER BY random() LIMIT 1)) b),
    s AS (SELECT c.*, (watch.fn_text_match(c.an, c.bn, cfg)).best AS best FROM c),
    b AS (SELECT s.*, CASE WHEN best >= th.band_high THEN 'high' WHEN best >= th.band_medium THEN 'medium' WHEN best >= th.floor THEN 'low' ELSE 'none' END AS band,
                 row_number() OVER (PARTITION BY CASE WHEN best >= th.band_high THEN 1 WHEN best >= th.band_medium THEN 2 WHEN best >= th.floor THEN 3 ELSE 4 END ORDER BY random()) AS r FROM s)
    INSERT INTO watch.label_pair (registry_id, kind, a_mark_id, b_mark_id, a_text, b_text, engine)
    SELECT reg, 'words', a_id, b_id, at, bt, jsonb_build_object('words', round(best, 4), 'band', band) FROM b
     WHERE r <= CEIL(k / 4.0) ORDER BY r LIMIT k
    ON CONFLICT (kind, a_mark_id, b_mark_id) DO NOTHING;
  ELSIF p_kind = 'picture' THEN
    WITH a AS (SELECT * FROM watch.fn_label_marks(p_registry) WHERE siglip_embedding IS NOT NULL ORDER BY random() LIMIT k),
    c AS (
      SELECT a.id AS a_id, b.id AS b_id, a.mark_text AS at, b.mark_text AS bt, b.how,
             1 - (a.siglip_embedding <=> b.siglip_embedding) AS s,
             CASE WHEN a.dino_embedding IS NOT NULL AND b.dino_embedding IS NOT NULL THEN 1 - (a.dino_embedding <=> b.dino_embedding) END AS d
        FROM a CROSS JOIN LATERAL (
          SELECT * FROM (
            (SELECT m.*, 'nearest' AS how FROM watch.published_mark m
              WHERE m.registry_id = a.registry_id AND m.id <> a.id AND m.siglip_embedding IS NOT NULL AND m.verify_state <> 'ai_extracted'
                AND m.application_no IS DISTINCT FROM a.application_no
              ORDER BY m.siglip_embedding <=> a.siglip_embedding LIMIT 1)
            UNION ALL
            (SELECT m.*, 'random' AS how FROM watch.published_mark m
              WHERE m.registry_id = a.registry_id AND m.id <> a.id AND m.siglip_embedding IS NOT NULL AND m.verify_state <> 'ai_extracted'
              ORDER BY random() LIMIT 1)) z ORDER BY random() LIMIT 1) b)
    INSERT INTO watch.label_pair (registry_id, kind, a_mark_id, b_mark_id, a_text, b_text, engine)
    SELECT reg, 'picture', a_id, b_id, COALESCE(at, '{}'), COALESCE(bt, '{}'),
           jsonb_build_object('siglip', round(s::numeric, 4), 'dino', round(d::numeric, 4), 'how', how,
                              'band', watch.fn_picture_band(s, d, false, cfg -> 'picture'))
      FROM c
    ON CONFLICT (kind, a_mark_id, b_mark_id) DO NOTHING;
  ELSIF p_kind = 'meaning' THEN
    WITH a AS (SELECT * FROM watch.fn_label_marks(p_registry) WHERE extraction -> 'meaning' ->> 'en' IS NOT NULL ORDER BY random() LIMIT k),
    c AS (
      SELECT a.id AS a_id, b.id AS b_id, a.mark_text AS at, b.mark_text AS bt, a.extraction -> 'meaning' AS am, b.extraction -> 'meaning' AS bm
        FROM a CROSS JOIN LATERAL (
          SELECT m.* FROM watch.fn_label_marks(p_registry) m
           WHERE m.id <> a.id AND m.extraction -> 'meaning' ->> 'en' IS NOT NULL
             AND string_to_array(lower(m.extraction -> 'meaning' ->> 'en'), ' ') && string_to_array(lower(a.extraction -> 'meaning' ->> 'en'), ' ')
           ORDER BY random() LIMIT 1) b)
    INSERT INTO watch.label_pair (registry_id, kind, a_mark_id, b_mark_id, a_text, b_text, engine)
    SELECT reg, 'meaning', a_id, b_id, at, bt, jsonb_build_object('a_meaning', am, 'b_meaning', bm) FROM c
    ON CONFLICT (kind, a_mark_id, b_mark_id) DO NOTHING;
  ELSIF p_kind = 'bilingual' THEN
    INSERT INTO watch.label_pair (registry_id, kind, a_mark_id, b_mark_id, a_text, b_text, engine)
    SELECT reg, 'bilingual', m.id, m.id, jsonb_build_object('en', m.mark_text ->> 'en'), jsonb_build_object('ar', m.mark_text ->> 'ar'),
           jsonb_build_object('words', round((watch.fn_text_match(jsonb_build_object('en', m.mark_text_norm ->> 'en'), jsonb_build_object('ar', m.mark_text_norm ->> 'ar'), cfg)).best, 4))
      FROM (SELECT * FROM watch.fn_label_marks(p_registry)
             WHERE COALESCE(mark_text_norm ->> 'en', '') <> '' AND COALESCE(mark_text_norm ->> 'ar', '') <> '' ORDER BY random() LIMIT k) m
    ON CONFLICT (kind, a_mark_id, b_mark_id) DO NOTHING;
  ELSE
    RAISE EXCEPTION 'unknown kind' USING ERRCODE = '22023';
  END IF;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

-- an answer; alike / not alike become a Test bench pair (words and pictures as published), can't tell does not
CREATE FUNCTION watch.fn_label_answer(p_id uuid, p_answer text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE l watch.label_pair; ma watch.published_mark; mb watch.published_mark;
BEGIN
  IF NOT watch.fn_is_labeller() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO l FROM watch.label_pair WHERE id = p_id FOR UPDATE;
  IF l.id IS NULL THEN RAISE EXCEPTION 'no such pair' USING ERRCODE = 'P0002'; END IF;
  IF (l.kind = 'bilingual' AND p_answer NOT IN ('sound', 'translation', 'unrelated', 'unsure'))
     OR (l.kind <> 'bilingual' AND p_answer NOT IN ('alike', 'not_alike', 'unsure')) THEN
    RAISE EXCEPTION 'bad answer' USING ERRCODE = '22023';
  END IF;
  UPDATE watch.label_pair SET answer = p_answer, answered_by = platform.current_user_id(), answered_at = now() WHERE id = p_id;
  DELETE FROM watch.bench_pair WHERE source = 'uae' AND ref = 'label:' || p_id;
  IF p_answer IN ('alike', 'not_alike') THEN
    SELECT * INTO ma FROM watch.published_mark WHERE id = l.a_mark_id;
    SELECT * INTO mb FROM watch.published_mark WHERE id = l.b_mark_id;
    -- the pictures' vectors as the watch holds them, under the publication's own key
    IF l.kind = 'picture' THEN
      INSERT INTO watch.bench_image (key, siglip, siglip_engine, dino, dino_engine, phash)
      SELECT x.extraction ->> 'image_key', x.siglip_embedding, x.extraction ->> 'siglip_engine', x.dino_embedding, x.extraction ->> 'dino_engine', x.extraction ->> 'image_phash'
        FROM watch.published_mark x WHERE x.id IN (l.a_mark_id, l.b_mark_id) AND x.extraction ? 'image_key'
      ON CONFLICT (key) DO NOTHING;
    END IF;
    INSERT INTO watch.bench_pair (source, ref, a_text, b_text, a_classes, b_classes, a_image_key, b_image_key, expected, note, added_by)
    VALUES ('uae', 'label:' || p_id,
            CASE WHEN l.kind = 'picture' THEN '{}'::jsonb ELSE COALESCE(l.a_text, '{}') END,
            CASE WHEN l.kind = 'picture' THEN '{}'::jsonb ELSE COALESCE(l.b_text, '{}') END,
            COALESCE(ma.classes, '{}'), COALESCE(mb.classes, '{}'),
            CASE WHEN l.kind = 'picture' THEN ma.extraction ->> 'image_key' END, CASE WHEN l.kind = 'picture' THEN mb.extraction ->> 'image_key' END,
            CASE p_answer WHEN 'alike' THEN 'alert' ELSE 'no_alert' END, 'UAE, judged by the watch team (' || l.kind || ')', platform.current_user_id());
  END IF;
END $$;

-- word pairs from marks printed in both scripts with as many words in each
CREATE FUNCTION watch.fn_word_equiv_harvest(p_registry text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
DECLARE reg uuid; n integer;
BEGIN
  IF NOT watch.fn_is_labeller() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO reg FROM registry.registry g JOIN watch.reuse_register u ON u.registry_id = g.id AND u.may_derive IS TRUE WHERE g.code = p_registry;
  IF reg IS NULL THEN RAISE EXCEPTION 'the re-use register does not allow deriving from this registry' USING ERRCODE = '22023'; END IF;
  WITH m AS (
    SELECT string_to_array(mark_text_norm ->> 'en', ' ') AS en, string_to_array(mark_text_norm ->> 'ar', ' ') AS ar
      FROM watch.fn_label_marks(p_registry) WHERE COALESCE(mark_text_norm ->> 'en', '') <> '' AND COALESCE(mark_text_norm ->> 'ar', '') <> ''),
  w AS (
    SELECT m.en[i] AS latin, m.ar[i] AS arabic FROM m, generate_series(1, cardinality(m.en)) i
     WHERE cardinality(m.en) = cardinality(m.ar) AND cardinality(m.en) BETWEEN 1 AND 4 AND char_length(m.en[i]) >= 2 AND char_length(m.ar[i]) >= 2),
  c AS (SELECT latin, arabic, count(*)::int AS marks FROM w GROUP BY latin, arabic)
  INSERT INTO watch.word_equiv (registry_id, latin, arabic, marks) SELECT reg, latin, arabic, marks FROM c
  ON CONFLICT (registry_id, latin, arabic) DO UPDATE SET marks = EXCLUDED.marks;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

CREATE FUNCTION watch.fn_word_equiv_decide(p_registry text, p_latin text, p_arabic text, p_decided text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, platform, public, pg_temp AS $$
BEGIN
  IF NOT watch.fn_is_labeller() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_decided NOT IN ('sound', 'translation', 'neither') THEN RAISE EXCEPTION 'bad answer' USING ERRCODE = '22023'; END IF;
  UPDATE watch.word_equiv e SET decided = p_decided, decided_by = platform.current_user_id(), decided_at = now()
    FROM registry.registry g WHERE g.id = e.registry_id AND g.code = p_registry AND e.latin = p_latin AND e.arabic = p_arabic;
  IF NOT FOUND THEN RAISE EXCEPTION 'no such word pair' USING ERRCODE = 'P0002'; END IF;
END $$;

-- the words printed in most of a registry's marks, for the weak-words list
CREATE FUNCTION watch.fn_frequent_words(p_registry text, p_limit integer)
RETURNS TABLE (script text, word text, marks integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
  WITH m AS (SELECT id, mark_text_norm FROM watch.fn_label_marks(p_registry) WHERE mark_text_norm IS NOT NULL),
  w AS (SELECT DISTINCT m.id, s.script, t AS word FROM m, (VALUES ('en'), ('ar')) s(script), unnest(string_to_array(m.mark_text_norm ->> s.script, ' ')) t
         WHERE char_length(t) >= 3)
  SELECT script, word, count(*)::int AS marks FROM w GROUP BY script, word
   ORDER BY count(*) DESC, word LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 60), 300))
$$;

REVOKE EXECUTE ON FUNCTION watch.fn_is_labeller(), watch.fn_label_marks(text), watch.fn_label_draw(text, text, integer), watch.fn_label_answer(uuid, text),
  watch.fn_word_equiv_harvest(text), watch.fn_word_equiv_decide(text, text, text, text), watch.fn_frequent_words(text, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_is_labeller(), watch.fn_label_draw(text, text, integer), watch.fn_label_answer(uuid, text),
  watch.fn_word_equiv_harvest(text), watch.fn_word_equiv_decide(text, text, text, text), watch.fn_frequent_words(text, integer) TO meesam_staff;

COMMIT;
