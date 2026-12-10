-- 0182: what a looser rule would accept for goods (Founder, 10 Dec 2026: "Explain: the list settled only 3 goods
-- lines. Show me examples if the rule is loosened"). A staff view only: nothing is accepted, used or changed by it.
-- The rule in force (0181): the whole item printed with a "?" must read as an item of a list. The looser rule shown
-- beside it: every word of that item is a word of a list. For each proposed goods line the view gives each such
-- item as printed and as read, whether it is an item of a list, and which of its words no list has.
BEGIN;

CREATE TABLE watch.nice_list_word (word text PRIMARY KEY);
ALTER TABLE watch.nice_list_word ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON watch.nice_list_word FROM PUBLIC;
INSERT INTO watch.nice_list_word (word)
SELECT DISTINCT w FROM registry.nice_list_item i, regexp_split_to_table(watch.fn_goods_key(replace(replace(COALESCE(i.ar, ''), '/', ' '), '،', ' ')), ' ') w
 WHERE i.ar IS NOT NULL AND char_length(w) >= 2;

CREATE FUNCTION watch.fn_print_goods_trial(p_mark_id uuid, p_printed text, p_reading text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, platform, public, pg_temp AS $$
DECLARE d text; r text; pa text[]; pb text[]; k record; da text[]; ra text[]; g int; out jsonb := '[]'::jsonb; missing text[]; v_key text; inlist boolean;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  pa := regexp_split_to_array(COALESCE(p_printed, ''), ' '); pb := regexp_split_to_array(COALESCE(p_reading, ''), ' ');
  IF cardinality(pa) <> cardinality(pb) THEN RETURN out; END IF;
  SELECT watch.fn_print_goods_separators(x.extraction ->> 'goods') INTO d FROM watch.published_mark x WHERE x.id = p_mark_id;
  IF d IS NULL THEN RETURN out; END IF;
  r := d;
  FOR k IN SELECT pa[s] AS dw, pb[s] AS rw FROM generate_subscripts(pa, 1) s ORDER BY char_length(pa[s]) DESC, s LOOP r := replace(r, k.dw, k.rw); END LOOP;
  da := regexp_split_to_array(d, '[،,;؛\n\r]+|\s[.]\s|[.]\s*$'); ra := regexp_split_to_array(r, '[،,;؛\n\r]+|\s[.]\s|[.]\s*$');
  IF cardinality(da) <> cardinality(ra) THEN RETURN out; END IF;
  FOR g IN 1 .. cardinality(da) LOOP
    CONTINUE WHEN da[g] !~ '[?�]';
    v_key := watch.fn_goods_key(ra[g]);
    inlist := v_key IS NOT NULL AND EXISTS (SELECT 1 FROM watch.nice_list_key q WHERE q.key = v_key);
    SELECT COALESCE(array_agg(w), '{}') INTO missing FROM regexp_split_to_table(COALESCE(watch.fn_goods_key(replace(ra[g], '/', ' ')), ''), ' ') w
     WHERE char_length(w) >= 2 AND NOT EXISTS (SELECT 1 FROM watch.nice_list_word l WHERE l.word = w);
    out := out || jsonb_build_object('printed', left(btrim(da[g]), 300), 'reads', left(btrim(ra[g]), 300), 'item', inlist,
                                     'words', (ra[g] !~ '[?�]' AND cardinality(missing) = 0 AND v_key IS NOT NULL), 'missing', to_jsonb(missing));
  END LOOP;
  RETURN out;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_print_goods_trial(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_print_goods_trial(uuid, text, text) TO meesam_staff, meesam_admin;

COMMIT;
