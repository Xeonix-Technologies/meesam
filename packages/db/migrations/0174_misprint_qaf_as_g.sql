-- 0174 — A "?" inside an Arabic word: "ق" is also the Latin "g" (Founder, 8 Dec 2026)
-- UAE 437320 (issue 309) prints the Arabic wording "شوقرهاي?" beside the Latin wording "SUGARHIVE": the "?" is "ڤ".
-- The Latin step did not see it because its table of letters gave "ق" as q, k, c only; in Gulf names "ق" is written
-- for "g" ("شوقر" is "sugar"). The table gains it, and the word-by-word step of 0170 now uses the one table of 0173
-- instead of its own copy. The waiting lines are read again.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_print_latin_pat(p_word text, OUT pat text, OUT cons integer) LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE ch text; alt text;
BEGIN
  pat := ''; cons := 0;
  FOREACH ch IN ARRAY regexp_split_to_array(COALESCE(p_word, ''), '') LOOP
    IF ch IN ('?', '�') THEN pat := pat || '(v|p|g|ch)[aeiouy]*';
    ELSIF ch IN ('ا', 'أ', 'إ', 'آ', 'ء', 'ؤ', 'ئ', 'و', 'ي', 'ى', 'ة', 'ه', 'ع', 'ـ') THEN pat := pat || '[aeiouywh]*';
    ELSE
      alt := CASE ch WHEN 'ب' THEN 'b|p' WHEN 'ت' THEN 't' WHEN 'ث' THEN 'th|s|t' WHEN 'ج' THEN 'j|g|dj' WHEN 'ح' THEN 'h' WHEN 'خ' THEN 'kh|k|h|ch'
             WHEN 'د' THEN 'd' WHEN 'ذ' THEN 'th|z|d' WHEN 'ر' THEN 'r' WHEN 'ز' THEN 'z|s' WHEN 'س' THEN 's|c|z' WHEN 'ش' THEN 'sh|ch|sch|ti|ci|s'
             WHEN 'ص' THEN 's|c' WHEN 'ض' THEN 'd' WHEN 'ط' THEN 't' WHEN 'ظ' THEN 'z' WHEN 'غ' THEN 'gh|g' WHEN 'ف' THEN 'f|v|ph'
             WHEN 'ق' THEN 'q|k|c|ck|g' WHEN 'ك' THEN 'k|c|ck|q|ch' WHEN 'ل' THEN 'l' WHEN 'م' THEN 'm' WHEN 'ن' THEN 'n'
             WHEN 'ڤ' THEN 'v' WHEN 'پ' THEN 'p' WHEN 'گ' THEN 'g' WHEN 'چ' THEN 'ch' END;
      IF alt IS NULL THEN pat := NULL; RETURN; END IF;
      pat := pat || '(?:' || alt || '){1,2}[aeiouy]*'; cons := cons + 1;
    END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION watch.fn_print_latin_letter(p_word text, p_latin text) RETURNS text LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE p record; t text; m text[]; hit text[] := '{}';
BEGIN
  IF p_word IS NULL OR p_latin IS NULL OR char_length(p_word) < 4 OR char_length(p_word) - char_length(translate(p_word, '?�', '')) <> 1 THEN RETURN NULL; END IF;
  SELECT * INTO p FROM watch.fn_print_latin_pat(p_word);
  IF p.pat IS NULL OR p.cons < 2 THEN RETURN NULL; END IF;       -- too little to go by
  FOR t IN SELECT DISTINCT replace(x, 'x', 'ks') FROM regexp_split_to_table(lower(p_latin), '[^a-z]+') x WHERE char_length(x) >= 3 LOOP
    m := regexp_match(t, '^' || p.pat || '$');
    IF m IS NOT NULL AND NOT (m[1] = ANY (hit)) THEN hit := hit || m[1]; END IF;
  END LOOP;
  IF cardinality(hit) <> 1 THEN RETURN NULL; END IF;
  RETURN regexp_replace(p_word, '[?�]', CASE hit[1] WHEN 'v' THEN 'ڤ' WHEN 'p' THEN 'پ' WHEN 'g' THEN 'گ' ELSE 'چ' END);
END $$;

DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT DISTINCT p.mark_id FROM watch.print_fix p WHERE p.state = 'waiting' LOOP PERFORM watch.fn_print_fix_mark(x.mark_id); END LOOP;
END $$;

COMMIT;
