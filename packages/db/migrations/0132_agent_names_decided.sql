-- 0132: one office printed in more than one way is counted on one line of the staff's Figures page, once the watch
-- operations lead or a System Administrator has approved it (Founder, 1 Dec 2026: "yes both, show me which need to be
-- merged before you do and I will approve it"). Nothing is merged by itself: Meesam proposes, a person decides.
--   spelling: names that differ only in dots, spaces, letter case or Arabic letter forms;
--   wording:  names that differ only in the words of the company form (the words are data: watch.agent_form_word).
-- The names stay as printed on every mark; only the count on Figures is grouped. Staff only (rule 13).
BEGIN;

CREATE FUNCTION watch.fn_agent_compact(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(replace(watch.fn_name_fold(p), ' ', ''), '')
$$;

-- The words of a company's legal form, folded as watch.fn_name_fold writes them. Data, so that a word is added without code.
CREATE TABLE watch.agent_form_word (word text PRIMARY KEY CHECK (word <> ''));
ALTER TABLE watch.agent_form_word ENABLE ROW LEVEL SECURITY;
CREATE POLICY agent_form_word_staff_read ON watch.agent_form_word FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.agent_form_word TO meesam_staff, meesam_admin;
INSERT INTO watch.agent_form_word (word)
  SELECT DISTINCT watch.fn_name_fold(w) FROM unnest(ARRAY[
    'llc', 'ltd', 'limited', 'co', 'company', 'inc', 'est', 'establishment', 'fze', 'fzco', 'fzc', 'fz', 'fzllc', 'plc', 'corp', 'corporation',
    U&'\0634\0631\0643\0629', U&'\0645\0624\0633\0633\0629', U&'\0630\0645\0645', U&'\0634\0630\0645\0645', U&'\0645\0645\062D', U&'\0634\0634\0648', U&'\0645\0646\0637\0642\0629', U&'\062D\0631\0629']) w
   WHERE watch.fn_name_fold(w) IS NOT NULL;

-- A name without its company-form words and without single letters (the letters of "L.L.C" or of its Arabic form), written together.
CREATE FUNCTION watch.fn_agent_core(p text) RETURNS text LANGUAGE sql STABLE AS $$
  SELECT COALESCE(
    (SELECT NULLIF(string_agg(t.w, '' ORDER BY t.ord), '')
       FROM unnest(string_to_array(watch.fn_name_fold(p), ' ')) WITH ORDINALITY AS t(w, ord)
      WHERE char_length(t.w) > 1 AND t.w NOT IN (SELECT f.word FROM watch.agent_form_word f)),
    watch.fn_agent_compact(p))
$$;

CREATE TABLE watch.agent_name_decision (
  registry_id        uuid NOT NULL REFERENCES registry.registry(id),
  agent_key          text NOT NULL CHECK (agent_key <> ''),   -- watch.fn_agent_key of the printed name (for 'wording': of the name it is counted under after 'spelling')
  level              text NOT NULL CHECK (level IN ('spelling', 'wording')),
  counts_as          text NOT NULL CHECK (counts_as <> ''),   -- the key it is counted under; its own key when it is kept apart
  decided_by_user_id uuid NULL REFERENCES core.app_user(id),
  decided_at         timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (registry_id, agent_key, level)
);
ALTER TABLE watch.agent_name_decision ENABLE ROW LEVEL SECURITY;
CREATE POLICY agent_name_decision_staff_read ON watch.agent_name_decision FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.agent_name_decision TO meesam_staff, meesam_admin;

-- The agent names a registry's bulletins print, with their marks; only where the re-use register allows deriving.
CREATE FUNCTION watch.fn_agent_units(p_registry_id uuid) RETURNS TABLE (agent_key text, name text, marks integer) LANGUAGE sql STABLE AS $$
  SELECT watch.fn_agent_key(m.agent_name), mode() WITHIN GROUP (ORDER BY btrim(m.agent_name)), count(*)::int
    FROM watch.published_mark m
   WHERE m.registry_id = p_registry_id AND watch.fn_agent_key(m.agent_name) IS NOT NULL
     AND EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = p_registry_id AND u.may_derive IS TRUE)
   GROUP BY 1
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_units(uuid) FROM PUBLIC;

-- The groups of names that look like one office and still hold a name nobody has decided. One row per name.
CREATE FUNCTION watch.fn_agent_name_proposals(p_registry_code text, p_level text)
RETURNS TABLE (group_key text, agent_key text, name text, marks integer, decided boolean, group_marks integer)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE v_reg uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR p_level IS NULL OR p_level NOT IN ('spelling', 'wording') THEN RAISE EXCEPTION 'registry and level are required' USING ERRCODE = '22023'; END IF;
  IF p_level = 'spelling' THEN
    RETURN QUERY
    WITH u AS (SELECT x.agent_key, x.name, x.marks, watch.fn_agent_compact(x.agent_key) AS gk,
                      EXISTS (SELECT 1 FROM watch.agent_name_decision d WHERE d.registry_id = v_reg AND d.level = 'spelling' AND d.agent_key = x.agent_key) AS decided
                 FROM watch.fn_agent_units(v_reg) x),
         g AS (SELECT u.gk, sum(u.marks)::int AS gm FROM u WHERE u.gk IS NOT NULL GROUP BY u.gk HAVING count(*) > 1 AND bool_or(NOT u.decided))
    SELECT u.gk, u.agent_key, u.name, u.marks, u.decided, g.gm FROM u JOIN g ON g.gk = u.gk;
  ELSE
    RETURN QUERY
    WITH s AS (SELECT COALESCE(d.counts_as, x.agent_key) AS k, x.name, x.marks
                 FROM watch.fn_agent_units(v_reg) x
                 LEFT JOIN watch.agent_name_decision d ON d.registry_id = v_reg AND d.level = 'spelling' AND d.agent_key = x.agent_key),
         u0 AS (SELECT s.k, (array_agg(s.name ORDER BY s.marks DESC, s.name))[1] AS nm, sum(s.marks)::int AS mk FROM s GROUP BY s.k),
         u AS (SELECT u0.k, u0.nm, u0.mk, watch.fn_agent_core(u0.k) AS gk, watch.fn_agent_compact(u0.k) AS ck,
                      EXISTS (SELECT 1 FROM watch.agent_name_decision d WHERE d.registry_id = v_reg AND d.level = 'wording' AND d.agent_key = u0.k) AS dec
                 FROM u0),
         -- names with the very same letters that were kept apart at 'spelling' are not asked about again here
         g AS (SELECT u.gk, sum(u.mk)::int AS gm FROM u WHERE u.gk IS NOT NULL GROUP BY u.gk HAVING count(*) > 1 AND bool_or(NOT u.dec) AND count(DISTINCT u.ck) > 1)
    SELECT u.gk, u.k, u.nm, u.mk, u.dec, g.gm FROM u JOIN g ON g.gk = u.gk;
  END IF;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_name_proposals(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_name_proposals(text, text) TO meesam_staff, meesam_admin;

-- A person's decisions on proposed groups: the names of a group in p_same are counted together under the name printed
-- most often (or under the one an earlier decision already chose); those of a group in p_apart stay apart and are not
-- asked about again. Only names nobody has decided are written; an earlier decision is never changed here.
CREATE FUNCTION watch.fn_agent_names_decide(p_registry_code text, p_level text, p_same text[], p_apart text[]) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
#variable_conflict use_column
DECLARE v_me uuid := platform.current_user_id(); v_reg uuid; n integer;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT g.id INTO v_reg FROM registry.registry g WHERE g.code = upper(btrim(p_registry_code));
  IF v_reg IS NULL OR p_level IS NULL OR p_level NOT IN ('spelling', 'wording') THEN RAISE EXCEPTION 'registry and level are required' USING ERRCODE = '22023'; END IF;
  WITH p AS (SELECT * FROM watch.fn_agent_name_proposals(p_registry_code, p_level)),
       canon AS (SELECT DISTINCT ON (p.group_key) p.group_key,
                        COALESCE((SELECT d.counts_as FROM watch.agent_name_decision d WHERE d.registry_id = v_reg AND d.level = p_level AND d.agent_key = p.agent_key), p.agent_key) AS counts_as
                   FROM p ORDER BY p.group_key, p.decided DESC, p.marks DESC, p.agent_key),
       ins AS (INSERT INTO watch.agent_name_decision (registry_id, agent_key, level, counts_as, decided_by_user_id)
                 SELECT v_reg, p.agent_key, p_level,
                        CASE WHEN p.group_key = ANY (COALESCE(p_same, '{}')) THEN c.counts_as ELSE p.agent_key END, v_me
                   FROM p JOIN canon c ON c.group_key = p.group_key
                  WHERE NOT p.decided AND (p.group_key = ANY (COALESCE(p_same, '{}')) OR p.group_key = ANY (COALESCE(p_apart, '{}')))
                 ON CONFLICT DO NOTHING RETURNING 1)
  SELECT count(*)::int INTO n FROM ins;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_agent_names_decide(text, text, text[], text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_agent_names_decide(text, text, text[], text[]) TO meesam_staff, meesam_admin;

COMMIT;
