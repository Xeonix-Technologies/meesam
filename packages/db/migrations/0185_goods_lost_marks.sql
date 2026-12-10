-- 0185: a "?" around a whole word of the goods is a lost mark, not a letter and not always a comma (Founder, 10 Dec
-- 2026, three screenshots: bulletin 317, page 511, for 447096 prints "?شوكولاتة?؛ ?خبز? و?كعك?؛ ?شطائر (سندويشات)?؛
-- … [?سندويشات?]؛ ?بيتزا?؛", and Meesam left "و?كعك?" waiting to be typed).
-- The registry wraps a term taken from its pick-list in a mark it cannot print, so the term comes out between two
-- "?". Where the applicant typed a separator after the term, the "?" stands for nothing; where two wrapped terms
-- follow each other with only a space between, the separator itself is missing (0177's case) and one comma is put,
-- not two. As in 0177 the word must be one the registry or a list prints whole ("no source, no correction"), and a
-- "?" after an alef is left alone here (it may be its hamza or a lam-alef).
--   "?خبز? و?كعك?؛"            -> "خبز، وكعك؛"
--   "?شطائر (سندويشات)?؛"       -> "شطائر (سندويشات)؛"
--   "بيتزا? ?خبز? ?سندويشات?"    -> "بيتزا، خبز، سندويشات"      (was "بيتزا، ،خبز، ،سندويشات،")
BEGIN;

CREATE FUNCTION watch.fn_print_goods_marks(p_goods text) RETURNS text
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
    v_trail := core ~ '[^اأإآ?�][?�]$';                      -- not after an alef: that "?" may be a hamza or a lam-alef
    IF v_trail THEN core := left(core, char_length(core) - 1); END IF;
    v_lead := core ~ '^و?[?�][ء-يٱ-ۓ]';
    IF v_lead THEN core := regexp_replace(core, '^(و?)[?�]', '\1'); END IF;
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

-- The goods as read: the lost marks and commas (0185, in place of 0177's step), then each item a list writes (0183).
CREATE OR REPLACE FUNCTION watch.fn_print_goods_separators(p_goods text) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE v text; d record; c text; v_pat text;
BEGIN
  v := watch.fn_print_goods_marks(p_goods);
  IF v IS NULL OR NOT watch.fn_print_damaged(v) THEN RETURN v; END IF;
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

-- the goods already stored are gone through again
DO $$ DECLARE x record; BEGIN
  FOR x IN SELECT m.id FROM watch.published_mark m WHERE m.extraction ->> 'goods' ~ '[?�]' LOOP
    PERFORM watch.fn_print_fix_mark(x.id);
  END LOOP;
END $$;

COMMIT;
