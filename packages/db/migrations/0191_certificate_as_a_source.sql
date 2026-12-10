-- 0191: the certificate as a source for a reading (Founder ruling 8 Dec 2026: "no source, no correction"; the issued
-- certificate is one of the sources, with the bulletin, the official list, staff typing from the page and the holder).
-- What is new:
--   * the owner's name and the goods and services read from a certificate are kept with its reading
--     (core.certificate_reading.owner_name, goods), stored by core.fn_certificate_reading_text_set;
--   * where the registry printed the same number's applicant, wording or goods with a "?", each damaged word is looked
--     for in the certificate's own text: a word of the certificate fits when it is the printed word with each "?"
--     standing for nothing, one letter or two (a hamza, a lost letter, a lam-alef). Only when every damaged word of
--     the line has exactly one fitting word is the line read from the certificate;
--   * a line that waits, or holds a proposal that says the same, is then in use with source "certificate" and the
--     holder is no longer asked; where a whole proposal says something else, nothing is decided by Meesam: the line
--     goes to the lead with what the certificate says beside it (print_fix.certificate_says);
--   * the certificate must be this record's: its number is the record's and its office is not another one.
-- The registry's print is never rewritten and the trademark record is not changed by any of this (rule 13).
-- RULING NEEDED: a certificate uploaded in one account bears out the reading of that number's published mark for
-- every account that holds the number, as the holder's "Yes, that is right" already does (0176). Narrower is possible.
BEGIN;

ALTER TABLE core.certificate_reading ADD COLUMN owner_name text NULL, ADD COLUMN goods text NULL;
COMMENT ON COLUMN core.certificate_reading.owner_name IS 'the proprietor as the certificate prints it (0191); NULL where none could be made out';
COMMENT ON COLUMN core.certificate_reading.goods IS 'the goods and services as the certificate prints them (0191), possibly shortened by the reader; NULL where none could be made out';

ALTER TABLE watch.print_fix ADD COLUMN certificate_says text NULL;
COMMENT ON COLUMN watch.print_fix.certificate_says IS 'what a certificate of this number reads for the line, where it differs from the reading held (0191); for the lead, never used by itself';

-- One damaged word read from a text printed whole: the one word of the text that the damaged word becomes.
CREATE FUNCTION watch.fn_print_word_from_text(p_damaged text, p_text text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE pat text; w text; hit text; n integer := 0;
BEGIN
  IF p_damaged IS NULL OR p_text IS NULL OR p_damaged !~ '[?�]' OR p_damaged !~ '[ء-يٱ-ۓ]' THEN RETURN NULL; END IF;
  SELECT '^' || string_agg(translate(regexp_replace(x.part, '[ً-ْٰـ]', '', 'g'), 'أإآؤئةى', 'اااويهي'), '[ء-يٱ-ۓ]{0,2}' ORDER BY x.o) || '$'
    INTO pat FROM regexp_split_to_table(p_damaged, '[?�]+') WITH ORDINALITY AS x(part, o);
  FOR w IN SELECT DISTINCT m[1] FROM regexp_matches(p_text, '[ء-يٱ-ۓ]+', 'g') AS m LOOP
    IF translate(regexp_replace(w, '[ً-ْٰـ]', '', 'g'), 'أإآؤئةى', 'اااويهي') ~ pat THEN
      -- two spellings of one word (a hamza written or not) are one word; two different words are no answer
      IF hit IS NULL OR watch.fn_normalise_arabic(hit) = watch.fn_normalise_arabic(w) THEN hit := COALESCE(hit, w); n := 1;
      ELSE RETURN NULL; END IF;
    END IF;
  END LOOP;
  RETURN CASE WHEN n = 1 THEN hit END;
END $$;

-- A whole line read from a text: every damaged word must be found; NULL otherwise.
CREATE FUNCTION watch.fn_print_line_from_text(p_printed text, p_text text) RETURNS text
LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE a text[]; i integer; d text; r text; seen boolean := false;
BEGIN
  IF p_printed IS NULL OR p_text IS NULL OR btrim(p_text) = '' THEN RETURN NULL; END IF;
  a := regexp_split_to_array(btrim(regexp_replace(p_printed, '\s+', ' ', 'g')), ' ');
  FOR i IN 1 .. COALESCE(cardinality(a), 0) LOOP
    d := (regexp_match(a[i], '([ء-يٱ-ۓ?�]*[?�][ء-يٱ-ۓ?�]*)'))[1];
    CONTINUE WHEN d IS NULL OR d !~ '[ء-يٱ-ۓ]';
    r := watch.fn_print_word_from_text(d, p_text);
    IF r IS NULL THEN RETURN NULL; END IF;
    a[i] := left(a[i], strpos(a[i], d) - 1) || r || substr(a[i], strpos(a[i], d) + char_length(d));
    seen := true;
  END LOOP;
  RETURN CASE WHEN seen THEN array_to_string(a, ' ') END;
END $$;

-- One line against the certificates of the records that hold its number. Returns what was done.
CREATE FUNCTION watch.fn_print_fix_certificate(p_fix_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE f watch.print_fix; m watch.published_mark; c record; v text; v_text text; v_code text;
BEGIN
  SELECT * INTO f FROM watch.print_fix WHERE id = p_fix_id;
  IF NOT FOUND OR f.field NOT IN ('applicant', 'wording', 'goods') OR (f.state = 'accepted' AND f.source IS NOT NULL) THEN RETURN NULL; END IF;
  SELECT * INTO m FROM watch.published_mark WHERE id = f.mark_id;
  IF NOT FOUND OR m.application_no IS NULL THEN RETURN NULL; END IF;
  SELECT g.code INTO v_code FROM registry.registry g WHERE g.id = m.registry_id;
  FOR c IN
    SELECT k.owner_name, k.goods, k.mark_text_ar
      FROM core.record r
      JOIN core.certificate_reading k ON k.record_id = r.id
      JOIN core.document d ON d.id = k.document_id AND d.removed_at IS NULL
     WHERE r.registry_id = m.registry_id AND r.removed_at IS NULL
       AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
       -- the certificate is this record's: its own number is the record's, and it is not another office's
       AND (core.fn_number_key(k.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
            OR core.fn_number_key(k.registration_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no)))
       AND (k.office_code IS NULL OR v_code IS NULL OR k.office_code = left(v_code, 2))
     ORDER BY k.read_at DESC
  LOOP
    v_text := CASE f.field WHEN 'applicant' THEN c.owner_name WHEN 'wording' THEN c.mark_text_ar ELSE c.goods END;
    v := watch.fn_print_line_from_text(f.printed, v_text);
    CONTINUE WHEN v IS NULL;
    IF NOT watch.fn_print_damaged(f.reading) AND watch.fn_normalise_arabic(f.reading) <> watch.fn_normalise_arabic(v) THEN
      -- a whole reading is held and the certificate says something else: a person decides
      UPDATE watch.print_fix SET certificate_says = v, state = 'waiting', source = NULL, decided_at = NULL, decided_by_user_id = NULL
       WHERE id = p_fix_id AND (state <> 'waiting' OR certificate_says IS DISTINCT FROM v);
      IF FOUND THEN PERFORM watch.fn_print_fix_apply(p_fix_id); END IF;
      RETURN 'differs';
    END IF;
    UPDATE watch.print_fix SET reading = v, state = 'accepted', source = 'certificate', certificate_says = NULL, decided_at = now(), decided_by_user_id = NULL WHERE id = p_fix_id;
    PERFORM watch.fn_print_fix_apply(p_fix_id);
    RETURN 'accepted';
  END LOOP;
  RETURN NULL;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_fix_certificate(uuid) FROM PUBLIC;

-- Every open line of the numbers one record holds; called when its certificate has just been read.
CREATE FUNCTION watch.fn_print_fix_from_certificate(p_record_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE x record; n integer := 0;
BEGIN
  FOR x IN
    SELECT f.id FROM core.record r
      JOIN watch.published_mark m ON m.registry_id = r.registry_id
           AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
      JOIN watch.print_fix f ON f.mark_id = m.id AND f.field IN ('applicant', 'wording', 'goods') AND NOT (f.state = 'accepted' AND f.source IS NOT NULL)
     WHERE r.id = p_record_id AND r.removed_at IS NULL
  LOOP
    IF watch.fn_print_fix_certificate(x.id) = 'accepted' THEN n := n + 1; END IF;
  END LOOP;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_fix_from_certificate(uuid) FROM PUBLIC;

-- A line that has just become a proposal or begun to wait is put to the certificates already held.
CREATE FUNCTION watch.trg_print_fix_certificate() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
BEGIN
  PERFORM watch.fn_print_fix_certificate(NEW.id);
  RETURN NULL;
END $$;
CREATE TRIGGER print_fix_certificate AFTER INSERT OR UPDATE OF state, reading ON watch.print_fix
  FOR EACH ROW WHEN (NEW.state IN ('proposed', 'waiting') AND NEW.field IN ('applicant', 'wording', 'goods'))
  EXECUTE FUNCTION watch.trg_print_fix_certificate();

-- The owner's name and the goods the reader found on a certificate, kept with its reading; the open lines follow.
CREATE FUNCTION core.fn_certificate_reading_text_set(p_document_id uuid, p_owner text, p_goods text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, watch, platform, public, pg_temp AS $$
DECLARE v_record uuid;
BEGIN
  SELECT d.record_id INTO v_record FROM core.document d WHERE d.id = p_document_id AND d.removed_at IS NULL AND d.doc_type IN ('ORC', 'REN');
  IF NOT FOUND OR NOT core.fn_i_hold_record(v_record) THEN
    RAISE EXCEPTION 'not a certificate of a record this account holds' USING ERRCODE = 'insufficient_privilege';
  END IF;
  UPDATE core.certificate_reading SET owner_name = left(NULLIF(btrim(p_owner), ''), 600), goods = left(NULLIF(btrim(p_goods), ''), 8000) WHERE document_id = p_document_id;
  IF NOT FOUND THEN RETURN 0; END IF;
  RETURN watch.fn_print_fix_from_certificate(v_record);
END $$;
REVOKE EXECUTE ON FUNCTION core.fn_certificate_reading_text_set(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION core.fn_certificate_reading_text_set(uuid, text, text) TO meesam_app;

-- certificates already read with the record's entry: their owner's name and goods are in the document's own reading
UPDATE core.certificate_reading k
   SET owner_name = left(NULLIF(btrim(d.extracted #>> '{fields,owner_name,value}'), ''), 600),
       goods = left(NULLIF(btrim(d.extracted #>> '{fields,goods,value}'), ''), 8000)
  FROM core.document d
 WHERE d.id = k.document_id AND d.extraction_status = 'extracted' AND jsonb_typeof(d.extracted -> 'fields') = 'object';
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT DISTINCT k.record_id FROM core.certificate_reading k WHERE k.owner_name IS NOT NULL OR k.goods IS NOT NULL OR k.mark_text_ar IS NOT NULL LOOP
    PERFORM watch.fn_print_fix_from_certificate(x.record_id);
  END LOOP;
END $$;

COMMIT;
