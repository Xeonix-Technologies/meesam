-- 0183: goods and services written as the list writes them (Founder, 10 Dec 2026, on the looser-rule view: "the rules
-- we applied in the corrections of the mark and owners reading are not applied in the goods and services descriptions;
-- if you read any description that is the same as the classification with a wrong spelling, correct it; if anything is
-- not in the classification keep it as it is").
-- What the view showed: "معالجة النفا?ات" was read "النفاات", "ا?عمال" as "اعمال", "ا?دارة" as "ادارة". The rule
-- "a ? after an alef is its hamza" was applied to every such "?", but there the "?" also stands for a lost letter
-- ("النفايات") or for a lam-alef written as one sign ("الأعمال"), and the reading dropped the hamza the list writes.
-- Now, for goods:
--   * an item printed with a "?" that is an item of a list once each "?" is read (nothing, where it follows an alef
--     and is its hamza; or one of the signs known to be lost, the lam-alef among them) is written as the list writes
--     it, hamza and all; it must fit one item only;
--   * an item that fits no item of a list is kept as printed;
--   * the lost commas (0177) are read first, since they say where an item ends.
-- This is the list bearing a reading out ("no source, no correction"): no proposal, nobody asked. The words left
-- damaged in other items keep their line as before (a proposal, not in use).
BEGIN;

CREATE TABLE watch.nice_list_alt (
  key          text NOT NULL,
  ar           text NOT NULL,
  list_code    text NOT NULL,
  basic_number text NOT NULL
);
CREATE INDEX nice_list_alt_key ON watch.nice_list_alt (key);
ALTER TABLE watch.nice_list_alt ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON watch.nice_list_alt FROM PUBLIC;
-- each item, each of its alternatives ("a / b"), and each without its bracketed note, with the text to write
INSERT INTO watch.nice_list_alt (key, ar, list_code, basic_number)
SELECT DISTINCT watch.fn_goods_key(v.txt), v.txt, i.list_code, i.basic_number
  FROM registry.nice_list_item i
  CROSS JOIN LATERAL (SELECT btrim(i.ar) AS alt UNION SELECT btrim(regexp_split_to_table(i.ar, '\s*/\s*'))) a
  CROSS JOIN LATERAL (SELECT a.alt AS txt UNION SELECT btrim(regexp_replace(regexp_replace(a.alt, '\[[^]]*\]|\([^)]*\)', ' ', 'g'), '\s+', ' ', 'g'))) v
 WHERE i.ar IS NOT NULL AND v.txt <> '' AND char_length(watch.fn_goods_key(v.txt)) >= 4;

-- One item printed with a "?": the list's own writing of it, or NULL when no item, or more than one, fits.
CREATE FUNCTION watch.fn_goods_item_from_list(p_item text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE k text; pat text; r record; v_first text; v_out text;
BEGIN
  IF p_item IS NULL OR p_item !~ '[?�]' OR char_length(p_item) > 300 THEN RETURN NULL; END IF;
  -- the "?" is held by a sign the normaliser leaves alone, so that "ا?" is not read here as a hamza only
  k := watch.fn_goods_key(regexp_replace(p_item, '[?�]', '۝', 'g'));
  IF k IS NULL OR char_length(replace(k, '۝', '')) < 4 OR char_length(k) - char_length(replace(k, '۝', '')) > 6 THEN RETURN NULL; END IF;
  pat := '^' || replace(replace(k, 'ا۝', 'ا(|ي|لا|ء|ءا|ه|ك|ف|ب|ج|و)'), '۝', '(ي|لا|ء|ءا|ه|ك|ف|ب|ج|و|ڤ|پ|گ|چ)') || '$';
  FOR r IN SELECT a.key, a.ar FROM watch.nice_list_alt a WHERE a.key ~ pat
            ORDER BY (a.list_code = 'AE-NCL13-2026') DESC, a.basic_number, a.ar LIMIT 40 LOOP
    IF v_first IS NULL THEN v_first := r.key; v_out := r.ar;
    ELSIF r.key <> v_first THEN RETURN NULL; END IF;        -- two different items fit: not settled by the list
  END LOOP;
  RETURN v_out;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_goods_item_from_list(text) FROM PUBLIC;

-- The goods as read: the lost commas (0177), then each item the list writes (0183). Everything else as printed.
ALTER FUNCTION watch.fn_print_goods_separators(text) RENAME TO fn_print_goods_commas;
CREATE FUNCTION watch.fn_print_goods_separators(p_goods text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE v text; d record; c text; v_pat text;
BEGIN
  v := watch.fn_print_goods_commas(p_goods);
  IF v IS NULL OR NOT watch.fn_print_damaged(v) THEN RETURN v; END IF;
  -- whole items first, then the alternatives inside an item ("a / b")
  FOREACH v_pat IN ARRAY ARRAY['[^،,;؛\n\r]+', '[^،,;؛\n\r/]+'] LOOP
    FOR d IN SELECT z.it FROM (SELECT DISTINCT btrim((regexp_matches(v, v_pat, 'g'))[1]) AS it) z
              WHERE z.it ~ '[?�]' ORDER BY char_length(z.it) DESC, z.it LIMIT 80 LOOP
      c := watch.fn_goods_item_from_list(d.it);
      IF c IS NOT NULL THEN v := replace(v, d.it, c); END IF;
    END LOOP;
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
    -- no reading in use for the words: the items the list corrected and the lost commas still stand, the rest stays as printed (0183)
    IF v IS NULL THEN
      SELECT NULLIF(watch.fn_print_goods_separators(x.extraction ->> 'goods'), x.extraction ->> 'goods') INTO v FROM watch.published_mark x WHERE x.id = f.mark_id;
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

-- the goods already stored are gone through again
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT m.id FROM watch.published_mark m WHERE m.extraction ->> 'goods' ~ '[?�]' LOOP
    PERFORM watch.fn_print_fix_mark(x.id);
  END LOOP;
END $$;

COMMIT;
