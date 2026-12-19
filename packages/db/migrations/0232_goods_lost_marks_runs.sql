-- 0232: several "?" together at the edge of a whole word are lost marks, like one (Founder ruling 19 Dec 2026: "yes").
-- Scenario 11, step 3: of the 38 goods lines waiting, about ten were a word the registry prints whole with two "?" at
-- its edge ("??بسكويت", "??خدمات", "??على"). Bulletin 331, page 602, for 463977 prints "بسكويت الويفر؛ ??بسكويت
-- السمسم؛": the two "?" stand before a whole word, after the separator, and for nothing. 0185 read one "?" at an edge;
-- a run of them is read the same way, under the same conditions: the word without them must be one the registry or a
-- list prints whole ("no source, no correction"), and a run after an alef is left alone.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_print_goods_marks(p_goods text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE v text := p_goods; d record; core text; v_lead boolean; v_trail boolean; v_new text; c_end constant text := E'\x01';
BEGIN
  IF p_goods IS NULL OR p_goods !~ '[?�]' THEN RETURN p_goods; END IF;
  -- a "?" against a bracket is a lost mark
  v := regexp_replace(v, '([)\]])[?�]', '\1' || c_end, 'g');
  v := regexp_replace(v, '([(\[])[?�](?=[ء-يٱ-ۓ])', '\1', 'g');
  -- each word with a "?" at its start, at its end, or straight after its "و"
  FOR d IN SELECT z.w FROM (SELECT DISTINCT (regexp_matches(v, '[ء-يٱ-ۓ?�]+', 'g'))[1] AS w) z
            WHERE z.w ~ '^[?�]|[?�]$|^و[?�]' AND z.w ~ '[ء-يٱ-ۓ]{3}' ORDER BY char_length(z.w) DESC, z.w LOOP
    core := d.w;
    v_trail := core ~ '[^اأإآ?�][?�]+$';                     -- not after an alef: that "?" may be a hamza or a lam-alef
    IF v_trail THEN core := regexp_replace(core, '[?�]+$', ''); END IF;      -- one "?" or several together (0232)
    v_lead := core ~ '^و?[?�]+[ء-يٱ-ۓ]';
    IF v_lead THEN core := regexp_replace(core, '^(و?)[?�]+', '\1'); END IF;
    CONTINUE WHEN NOT (v_lead OR v_trail) OR core ~ '[?�]' OR char_length(core) < 3;
    CONTINUE WHEN NOT EXISTS (SELECT 1 FROM watch.print_vocab k WHERE k.word = core OR (core ~ '^و.{3,}' AND k.word = substr(core, 2)));
    v_new := core || CASE WHEN v_trail THEN c_end ELSE '' END;
    v := regexp_replace(v, '(^|[^ء-يٱ-ۓ?�])' || regexp_replace(d.w, '([?])', '[?]', 'g') || '(?![ء-يٱ-ۓ?�])', '\1' || v_new, 'g');
  END LOOP;
  -- the end of a wrapped term: nothing where a separator, a bracket or the end follows; else the missing comma
  v := regexp_replace(v, c_end || '(?=\s*([؛،,;.)\]]|$))', '', 'g');
  v := regexp_replace(v, c_end || '\s*', '، ', 'g');
  RETURN v;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_goods_marks(text) FROM PUBLIC;

-- the goods already stored that carry two "?" together are gone through again
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT m.id FROM watch.published_mark m WHERE m.extraction ->> 'goods' ~ '[?�]{2}' LOOP
    PERFORM watch.fn_print_fix_mark(x.id);
  END LOOP;
END $$;

COMMIT;
