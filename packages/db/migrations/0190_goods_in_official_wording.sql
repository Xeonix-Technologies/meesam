-- 0190: published goods and services shown in the official wording of another language (Founder, 10 Dec 2026: "next
-- to the trade mark add small buttons, each for a different language. Say I am a French mark owner or agent, applied
-- in the UAE or any other Arab country: the publication will be in Arabic, the details of goods and services in
-- Arabic; by clicking FR I get it in French, using the official list. Not our translation, using exactly the meaning
-- from both Arabic and French").
-- How: each item of the published goods (the text as read: lost marks, lost commas and items corrected to the list,
-- 0183 to 0185) is looked for in the ministry's Arabic lists (watch.nice_list_alt); an item found carries its basic
-- number, and that number's term in WIPO's list in force is its official wording in English, French or Spanish
-- (registry.nice_term). An item that is in no list is given back as published: Meesam does not translate it here.
-- Where the same Arabic wording stands under several numbers, a number of one of the mark's own classes is taken.
-- A reference lookup only: it reads no account's data and changes nothing.
BEGIN;

CREATE FUNCTION watch.fn_goods_official(p_goods text, p_classes integer[], p_lang text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
DECLARE v text; it text; out jsonb := '[]'::jsonb; v_key text; v_no text; v_term text; n int := 0;
BEGIN
  IF p_goods IS NULL OR btrim(p_goods) = '' OR p_lang IS NULL OR p_lang !~ '^[a-z]{2}$' THEN RETURN out; END IF;
  v := watch.fn_print_goods_separators(left(p_goods, 20000));
  v := regexp_replace(v, '^\s*(الفئة|الفئه)\s*[0-9٠-٩]+\s*[:：]?\s*', '');
  FOR it IN SELECT btrim(x, E' \t.') FROM regexp_split_to_table(v, '[،,;؛\n\r]+') x LOOP
    CONTINUE WHEN it IS NULL OR it = '';
    n := n + 1; EXIT WHEN n > 400;
    v_key := watch.fn_goods_key(it); v_no := NULL; v_term := NULL;
    IF v_key IS NOT NULL AND it !~ '[?�]' THEN
      SELECT a.basic_number, t.term ->> p_lang INTO v_no, v_term
        FROM watch.nice_list_alt a
        JOIN registry.nice_term t ON t.basic_number = a.basic_number AND t.term ? p_lang
             AND t.in_force_from <= current_date AND (t.in_force_until IS NULL OR t.in_force_until > current_date)
       WHERE a.key = v_key AND a.basic_number ~ '^[0-9]{6}$' AND a.list_code NOT LIKE '%-H'
       ORDER BY (left(a.basic_number, 2)::int = ANY (COALESCE(p_classes, '{}'))) DESC, (a.list_code = 'AE-NCL13-2026') DESC, a.basic_number
       LIMIT 1;
    END IF;
    out := out || jsonb_build_object('p', it, 't', v_term, 'no', v_no);
  END LOOP;
  RETURN out;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_goods_official(text, integer[], text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_goods_official(text, integer[], text) TO meesam_app, meesam_staff, meesam_admin;

-- A trademark's own goods as the registry published them (the latest issue that printed its number), for its holder:
-- the text, where it was published, and its items in the official wording of the language asked for.
CREATE FUNCTION watch.fn_record_published_goods(p_record_id uuid, p_lang text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT jsonb_build_object('goods', COALESCE(m.goods_read, m.extraction ->> 'goods'), 'issue_no', i.issue_no, 'published_on', m.publication_date,
                            'items', CASE WHEN p_lang IS NULL THEN NULL ELSE watch.fn_goods_official(COALESCE(m.goods_read, m.extraction ->> 'goods'), m.classes::int[], p_lang) END)
    FROM core.record r
    JOIN watch.published_mark m ON m.registry_id = r.registry_id AND m.verify_state <> 'ai_extracted'
         AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE r.id = p_record_id AND r.removed_at IS NULL AND platform.current_account_id() IS NOT NULL
     AND core.fn_can_access(r.id, platform.current_account_id())
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
     AND COALESCE(m.extraction ->> 'goods', '') <> ''
   ORDER BY m.publication_date DESC LIMIT 1
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_record_published_goods(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_record_published_goods(uuid, text) TO meesam_app;

COMMIT;
