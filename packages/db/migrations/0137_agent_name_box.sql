-- 0137: the P.O. box as a sign that two printed names are one office (Founder, 1 Dec 2026: two names one letter
-- apart, "the address in both are the same, this is one way to link"). The bulletin prints the applicant's address;
-- where the name in the agent field is the applicant itself (an owner who filed for itself) that address is the
-- name's own, and its P.O. box is given with the name to the console's near-names check. A P.O. box is shared by many
-- companies, so it only supports a proposal between names that already start alike; a person still decides.
BEGIN;

-- The number of a P.O. box written in an address, in Arabic or English, with Western or Arabic-Indic digits.
CREATE FUNCTION watch.fn_po_box(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT (regexp_match(translate(COALESCE(p, ''), U&'\0660\0661\0662\0663\0664\0665\0666\0667\0668\0669', '0123456789'),
                       U&'(?:\0635\\s*\\.?\\s*\0628|\0635\0646\062F\0648\0642\\s+(?:\0627\0644)?\0628\0631\064A\062F|p\\s*\\.?\\s*o\\s*\\.?\\s*box)[\\s:.,\060C-]*([0-9]{2,7})', 'i'))[1]
$$;

DROP FUNCTION watch.fn_agent_names_all(text);
CREATE FUNCTION watch.fn_agent_names_all(p_registry_code text)
RETURNS TABLE (agent_key text, name text, marks integer, counts_as text, fold text, box text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE v_reg uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL THEN RAISE EXCEPTION 'registry is required' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  WITH own AS (   -- the P.O. box printed most often on the marks a name filed for itself
    SELECT watch.fn_agent_key(m.agent_name) AS k, mode() WITHIN GROUP (ORDER BY watch.fn_po_box(m.extraction ->> 'applicant_address')) AS b
      FROM watch.published_mark m
     WHERE m.registry_id = v_reg AND watch.fn_agent_key(m.agent_name) IS NOT NULL
       AND watch.fn_agent_compact(m.agent_name) = watch.fn_agent_compact(m.applicant_name)
       AND watch.fn_po_box(m.extraction ->> 'applicant_address') IS NOT NULL
     GROUP BY 1)
  SELECT x.agent_key, x.name, x.marks, COALESCE(d2.counts_as, d1.counts_as, x.agent_key), watch.fn_name_fold(x.agent_key), own.b
    FROM watch.fn_agent_units(v_reg) x
    LEFT JOIN own ON own.k = x.agent_key
    LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = v_reg AND d1.level = 'spelling' AND d1.agent_key = x.agent_key
    LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = v_reg AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, x.agent_key);
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_names_all(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_names_all(text) TO meesam_staff, meesam_admin;

COMMIT;
