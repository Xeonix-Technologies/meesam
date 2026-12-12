-- 0203: goods in the official wording: an item that is a list item behind the word "خدمات" ("services") counts
-- (Founder ruling 12 Dec 2026: "yes to 1, 2 and 3"; "if it is in the certificate or publication it means that the
-- registry accepted, even if not the same in wording").
-- 1. "خدمات الدعاية والإعلان" is shown as the list's item "الدعاية والإعلان" (350039) words it. Only that one word,
--    only at the start of an item, and only when the item as written is not itself a list item ('s': true marks it).
-- 2. An older edition's item wording already reaches today's wording through its basic number (the ministry's
--    10th edition list is held); this migration adds the test for it, nothing else.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_goods_official(p_goods text, p_classes integer[], p_lang text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
DECLARE v text; it text; out jsonb := '[]'::jsonb; v_key text; v_no text; v_term text; v_head boolean; v_serv boolean; n int := 0; k text; pass int;
BEGIN
  IF p_goods IS NULL OR btrim(p_goods) = '' OR p_lang IS NULL OR p_lang !~ '^[a-z]{2}$' THEN RETURN out; END IF;
  v := watch.fn_print_goods_separators(left(p_goods, 20000));
  v := regexp_replace(v, '^\s*(لل|ال)?فئ[ةه]\s*[:：]?\s*[0-9٠-٩]+\s*[-–—:：]?\s*', '');
  FOR it IN SELECT btrim(x, E' \t.') FROM regexp_split_to_table(v, '[،,;؛\n\r]+') x LOOP
    CONTINUE WHEN it IS NULL OR it = '';
    n := n + 1; EXIT WHEN n > 400;
    v_key := watch.fn_goods_key(it); v_no := NULL; v_term := NULL; v_head := false; v_serv := false;
    IF v_key IS NOT NULL AND it !~ '[?�]' THEN
      -- first the item as written; then, if it is not a list item, the item without the word "خدمات" before it
      FOR pass IN 1..2 LOOP
        k := CASE pass WHEN 1 THEN v_key WHEN 2 THEN CASE WHEN it ~ '^خدمات\s+\S' THEN watch.fn_goods_key(regexp_replace(it, '^خدمات\s+', '')) END END;
        CONTINUE WHEN k IS NULL;
        SELECT a.basic_number, t.term ->> p_lang INTO v_no, v_term
          FROM watch.nice_list_alt a
          JOIN registry.nice_term t ON t.basic_number = a.basic_number AND t.term ? p_lang
               AND t.in_force_from <= current_date AND (t.in_force_until IS NULL OR t.in_force_until > current_date)
         WHERE a.key = k AND a.basic_number ~ '^[0-9]{6}$' AND a.list_code NOT LIKE '%-H'
         ORDER BY (left(a.basic_number, 2)::int = ANY (COALESCE(p_classes, '{}'))) DESC, (a.list_code = 'AE-NCL13-2026') DESC, a.basic_number
         LIMIT 1;
        IF v_term IS NOT NULL THEN v_serv := (pass = 2); EXIT; END IF;
      END LOOP;
      IF v_term IS NULL THEN
        v_no := NULL;
        v_head := EXISTS (SELECT 1 FROM watch.nice_list_alt a WHERE a.key = v_key AND a.list_code LIKE '%-H');
      END IF;
    END IF;
    out := out || jsonb_build_object('p', it, 't', v_term, 'no', v_no, 'h', v_head, 's', v_serv);
  END LOOP;
  RETURN out;
END $$;

COMMIT;
