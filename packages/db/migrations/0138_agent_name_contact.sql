-- 0138: more signs that two printed names are one office (Founder, 2 Dec 2026: "use more information like" the
-- address, the telephone and the e-mail). Where an applicant typed a telephone number or an e-mail into its address,
-- the bulletin prints it; for a name that filed for itself these are its own. The console's near-names check gets
-- them only as fingerprints (md5), enough to see that two names have the same one: the number and the e-mail
-- themselves are not given out, not shown, and not kept anywhere new (rule 13: no contact list, no contact made).
BEGIN;

-- The first e-mail written in a text, in small letters.
CREATE FUNCTION watch.fn_text_email(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT lower((regexp_match(COALESCE(p, ''), '([A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)'))[1])
$$;

-- The telephone number written after a word for telephone, as its last eight digits (so that +971 4 …, 04 … and 4 … are one number).
CREATE FUNCTION watch.fn_text_phone(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN length(d.digits) >= 7 THEN right(d.digits, 8) END
    FROM (SELECT regexp_replace(COALESCE((regexp_match(translate(COALESCE(p, ''), U&'\0660\0661\0662\0663\0664\0665\0666\0667\0668\0669', '0123456789'),
            U&'(?:\0647\0627\062A\0641|\062A\0644\0641\0648\0646|\062A\0644\064A\0641\0648\0646|\0645\0648\0628\0627\064A\0644|\062C\0648\0627\0644|tel|telephone|phone|mobile|mob)[\\s:.,\060C-]*(\\+?[0-9][0-9 ()-]{5,18})', 'i'))[1], ''), '[^0-9]', '', 'g') AS digits) d
$$;

DROP FUNCTION watch.fn_agent_names_all(text);
CREATE FUNCTION watch.fn_agent_names_all(p_registry_code text)
RETURNS TABLE (agent_key text, name text, marks integer, counts_as text, fold text, box text, phone text, email text, addr text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE v_reg uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL THEN RAISE EXCEPTION 'registry is required' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  WITH mine AS (   -- the marks a name filed for itself: the address printed on them is its own
    SELECT watch.fn_agent_key(m.agent_name) AS k, m.extraction ->> 'applicant_address' AS a
      FROM watch.published_mark m
     WHERE m.registry_id = v_reg AND watch.fn_agent_key(m.agent_name) IS NOT NULL
       AND watch.fn_agent_compact(m.agent_name) = watch.fn_agent_compact(m.applicant_name)
       AND NULLIF(btrim(m.extraction ->> 'applicant_address'), '') IS NOT NULL),
  own AS (         -- what is printed most often for each; the telephone, the e-mail and the whole address only as fingerprints
    SELECT mine.k,
           mode() WITHIN GROUP (ORDER BY watch.fn_po_box(mine.a)) FILTER (WHERE watch.fn_po_box(mine.a) IS NOT NULL) AS b,
           md5(mode() WITHIN GROUP (ORDER BY watch.fn_text_phone(mine.a)) FILTER (WHERE watch.fn_text_phone(mine.a) IS NOT NULL)) AS ph,
           md5(mode() WITHIN GROUP (ORDER BY watch.fn_text_email(mine.a)) FILTER (WHERE watch.fn_text_email(mine.a) IS NOT NULL)) AS em,
           md5(mode() WITHIN GROUP (ORDER BY watch.fn_agent_compact(mine.a)) FILTER (WHERE length(watch.fn_agent_compact(mine.a)) >= 20 AND mine.a ~ '[0-9]')) AS ad
      FROM mine GROUP BY mine.k)
  SELECT x.agent_key, x.name, x.marks, COALESCE(d2.counts_as, d1.counts_as, x.agent_key), watch.fn_name_fold(x.agent_key), own.b, own.ph, own.em, own.ad
    FROM watch.fn_agent_units(v_reg) x
    LEFT JOIN own ON own.k = x.agent_key
    LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = v_reg AND d1.level = 'spelling' AND d1.agent_key = x.agent_key
    LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = v_reg AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, x.agent_key);
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_names_all(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_names_all(text) TO meesam_staff, meesam_admin;

COMMIT;
