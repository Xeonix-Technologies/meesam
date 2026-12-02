-- 0139: the names given to the console's near-names check are worked out quickly. With the 2024 issues loaded, the
-- function of 0138 took many seconds (the telephone was looked for in every address with a slow pattern, and every
-- sign was worked out twice for every mark), and the "Review and decide" page could not finish loading (reported by
-- the Founder, 2 Dec 2026). Same results as 0138; only the way they are reached changes:
--   - a mark counts as "filed for itself" after a cheap first look (the first letters) before the full comparison;
--   - each sign is read once per mark;
--   - the telephone is looked for only in an address that has a word for telephone, in small letters, without the
--     case-blind search.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_text_phone(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN length(d.digits) >= 7 THEN right(d.digits, 8) END
    FROM (SELECT regexp_replace(COALESCE((regexp_match(translate(lower(COALESCE(p, '')), U&'\0660\0661\0662\0663\0664\0665\0666\0667\0668\0669', '0123456789'),
            U&'(?:\0647\0627\062A\0641|\062A\0644\0641\0648\0646|\062A\0644\064A\0641\0648\0646|\0645\0648\0628\0627\064A\0644|\062C\0648\0627\0644|tel|telephone|phone|mobile|mob)[\\s:.,\060C-]*(\\+?[0-9][0-9 ()-]{5,18})'))[1], ''), '[^0-9]', '', 'g') AS digits) d
$$;

CREATE OR REPLACE FUNCTION watch.fn_agent_names_all(p_registry_code text)
RETURNS TABLE (agent_key text, name text, marks integer, counts_as text, fold text, box text, phone text, email text, addr text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE v_reg uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL THEN RAISE EXCEPTION 'registry is required' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  WITH mine AS MATERIALIZED (   -- the marks a name filed for itself: the address printed on them is its own
    SELECT watch.fn_agent_key(m.agent_name) AS k, m.extraction ->> 'applicant_address' AS a
      FROM watch.published_mark m
     WHERE m.registry_id = v_reg AND m.agent_name IS NOT NULL AND m.applicant_name IS NOT NULL
       AND left(lower(btrim(m.agent_name)), 2) = left(lower(btrim(m.applicant_name)), 2)
       AND watch.fn_agent_compact(m.agent_name) = watch.fn_agent_compact(m.applicant_name)
       AND NULLIF(btrim(m.extraction ->> 'applicant_address'), '') IS NOT NULL),
  one AS MATERIALIZED (         -- each sign read once per mark
    SELECT mine.k, watch.fn_po_box(mine.a) AS b,
           CASE WHEN mine.a ~ U&'\0647\0627\062A\0641|\0644\0641\0648\0646|\0645\0648\0628\0627\064A\0644|\062C\0648\0627\0644|[Tt][Ee][Ll]|[Pp][Hh][Oo][Nn][Ee]|[Mm][Oo][Bb]' THEN watch.fn_text_phone(mine.a) END AS ph,
           CASE WHEN strpos(mine.a, '@') > 0 THEN watch.fn_text_email(mine.a) END AS em,
           CASE WHEN length(mine.a) >= 20 AND mine.a ~ '[0-9]' THEN watch.fn_agent_compact(mine.a) END AS ad
      FROM mine),
  own AS (                      -- what is printed most often for each; the telephone, the e-mail and the whole address only as fingerprints
    SELECT one.k,
           mode() WITHIN GROUP (ORDER BY one.b) FILTER (WHERE one.b IS NOT NULL) AS b,
           md5(mode() WITHIN GROUP (ORDER BY one.ph) FILTER (WHERE one.ph IS NOT NULL)) AS ph,
           md5(mode() WITHIN GROUP (ORDER BY one.em) FILTER (WHERE one.em IS NOT NULL)) AS em,
           md5(mode() WITHIN GROUP (ORDER BY one.ad) FILTER (WHERE length(one.ad) >= 20)) AS ad
      FROM one GROUP BY one.k)
  SELECT x.agent_key, x.name, x.marks, COALESCE(d2.counts_as, d1.counts_as, x.agent_key), watch.fn_name_fold(x.agent_key), own.b, own.ph, own.em, own.ad
    FROM watch.fn_agent_units(v_reg) x
    LEFT JOIN own ON own.k = x.agent_key
    LEFT JOIN watch.agent_name_decision d1 ON d1.registry_id = v_reg AND d1.level = 'spelling' AND d1.agent_key = x.agent_key
    LEFT JOIN watch.agent_name_decision d2 ON d2.registry_id = v_reg AND d2.level = 'wording' AND d2.agent_key = COALESCE(d1.counts_as, x.agent_key);
END $$;

COMMIT;
