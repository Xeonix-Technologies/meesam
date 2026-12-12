-- 0202: goods in the official wording, where the goods are the words of the class heading
-- (Founder, 12 Dec 2026: "the languages selection in goods and services working with no information").
-- A certificate often gives, as a mark's goods, the heading of its class ("Advertising; business management; ...")
-- behind a label ("للفئة : 35 -"). Those are not items of the alphabetical list, so every line said "not in the
-- official list" and nothing else. Now:
--   * the label before the goods ("الفئة 35:", "للفئة : 35 -") is left out of the first item;
--   * an item that is a part of a class heading Meesam holds is marked so ('h': true), not "in no list";
--   * registry.fn_class_heading gives the class heading as issued in a language, to show beside the items.
-- Still the official texts only, never a translation by Meesam (ruling of 10 Dec 2026).
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_goods_official(p_goods text, p_classes integer[], p_lang text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
DECLARE v text; it text; out jsonb := '[]'::jsonb; v_key text; v_no text; v_term text; v_head boolean; n int := 0;
BEGIN
  IF p_goods IS NULL OR btrim(p_goods) = '' OR p_lang IS NULL OR p_lang !~ '^[a-z]{2}$' THEN RETURN out; END IF;
  v := watch.fn_print_goods_separators(left(p_goods, 20000));
  v := regexp_replace(v, '^\s*(لل|ال)?فئ[ةه]\s*[:：]?\s*[0-9٠-٩]+\s*[-–—:：]?\s*', '');
  FOR it IN SELECT btrim(x, E' \t.') FROM regexp_split_to_table(v, '[،,;؛\n\r]+') x LOOP
    CONTINUE WHEN it IS NULL OR it = '';
    n := n + 1; EXIT WHEN n > 400;
    v_key := watch.fn_goods_key(it); v_no := NULL; v_term := NULL; v_head := false;
    IF v_key IS NOT NULL AND it !~ '[?�]' THEN
      SELECT a.basic_number, t.term ->> p_lang INTO v_no, v_term
        FROM watch.nice_list_alt a
        JOIN registry.nice_term t ON t.basic_number = a.basic_number AND t.term ? p_lang
             AND t.in_force_from <= current_date AND (t.in_force_until IS NULL OR t.in_force_until > current_date)
       WHERE a.key = v_key AND a.basic_number ~ '^[0-9]{6}$' AND a.list_code NOT LIKE '%-H'
       ORDER BY (left(a.basic_number, 2)::int = ANY (COALESCE(p_classes, '{}'))) DESC, (a.list_code = 'AE-NCL13-2026') DESC, a.basic_number
       LIMIT 1;
      IF v_term IS NULL THEN
        v_head := EXISTS (SELECT 1 FROM watch.nice_list_alt a WHERE a.key = v_key AND a.list_code LIKE '%-H');
      END IF;
    END IF;
    out := out || jsonb_build_object('p', it, 't', v_term, 'no', v_no, 'h', v_head);
  END LOOP;
  RETURN out;
END $$;

CREATE FUNCTION registry.fn_class_heading(p_number integer, p_lang text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = registry, public, pg_temp AS $$
  SELECT c.heading_text ->> p_lang FROM registry.nice_class c WHERE c.number = p_number AND p_lang ~ '^[a-z]{2}$'
$$;
REVOKE EXECUTE ON FUNCTION registry.fn_class_heading(integer, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION registry.fn_class_heading(integer, text) TO meesam_app, meesam_staff, meesam_admin;

COMMIT;
