-- 0222: the same-mark note, second step (Founder's timing of 16 Dec 2026 after 0221: 4 s of the Dashboard's 4.2 s, at its limit).
-- 0221 removed the question asked once per trademark (47 s). What remained: the planner read every published mark of the
-- registry to find the few that carry the account's numbers. Those rows are wide (picture vectors, the extraction), so the
-- read alone takes seconds on a full database and nothing on the small test one. Each number and each applicant is now
-- looked up through its index, whatever the planner estimates. What the note lists is unchanged.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_same_mark_pairs(p_account_id uuid, p_record_id uuid, p_mark_id uuid)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_id uuid, number_key text, publication_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp SET jit = off AS $$
  WITH held AS MATERIALIZED (
    SELECT DISTINCT r.id, r.registry_id, r.created_at, k.key
      FROM core.v_record_access v
      JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL
      CROSS JOIN LATERAL (VALUES (core.fn_number_key(r.application_no)), (core.fn_number_key(r.registration_no))) k(key)
     WHERE v.account_id = p_account_id AND k.key IS NOT NULL
  ), own AS MATERIALIZED (
    SELECT DISTINCT h.id AS record_id, h.created_at, o.registry_id, core.fn_number_key(o.application_no) AS number_key,
           watch.fn_applicant_key(COALESCE(o.applicant_read, o.applicant_name)) AS applicant_key,
           watch.fn_wording_key(o.mark_text_norm ->> 'en') AS en, watch.fn_wording_key(o.mark_text_norm ->> 'ar') AS ar
      FROM held h
      -- OFFSET 0 keeps this a lookup through the index for each number held: the planner otherwise reads every published
      -- mark of the registry, rows that carry the pictures' vectors and the whole extraction (4 s on staging, 16 Dec 2026)
      JOIN LATERAL (SELECT p.registry_id, p.application_no, p.applicant_read, p.applicant_name, p.mark_text_norm, p.verify_state
                      FROM watch.published_mark p
                     WHERE p.registry_id = h.registry_id AND p.application_no IS NOT NULL AND core.fn_number_key(p.application_no) = h.key
                    OFFSET 0) o ON true
      JOIN watch.reuse_register u ON u.registry_id = o.registry_id AND u.may_show IS TRUE
     WHERE (p_record_id IS NULL OR h.id = p_record_id) AND o.verify_state <> 'ai_extracted'
       AND watch.fn_applicant_key(COALESCE(o.applicant_read, o.applicant_name)) IS NOT NULL
       AND COALESCE(o.mark_text_norm ->> 'en', '') || COALESCE(o.mark_text_norm ->> 'ar', '') <> ''
  ), applicant AS MATERIALIZED (
    SELECT DISTINCT o.registry_id, o.applicant_key FROM own o
  ), cand AS MATERIALIZED (
    SELECT m.id, m.registry_id, a.applicant_key, core.fn_number_key(m.application_no) AS number_key, m.publication_date,
           watch.fn_wording_key(m.mark_text_norm ->> 'en') AS en, watch.fn_wording_key(m.mark_text_norm ->> 'ar') AS ar
      FROM applicant a
      JOIN LATERAL (SELECT p.id, p.registry_id, p.application_no, p.publication_date, p.mark_text_norm, p.verify_state
                      FROM watch.published_mark p
                     WHERE p.registry_id = a.registry_id AND p.applicant_name IS NOT NULL
                       AND watch.fn_applicant_key(COALESCE(p.applicant_read, p.applicant_name)) = a.applicant_key
                    OFFSET 0) m ON true
     WHERE m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
       AND (p_mark_id IS NULL OR m.id = p_mark_id)
       -- a number the account already holds, as an application or a registration number, is not another application
       AND NOT EXISTS (SELECT 1 FROM held h WHERE h.registry_id = m.registry_id AND h.key = core.fn_number_key(m.application_no))
       AND NOT EXISTS (SELECT 1 FROM watch.same_mark_dismissed d
                        WHERE d.account_id = p_account_id AND d.registry_id = m.registry_id AND d.number_key = core.fn_number_key(m.application_no))
  ), pair AS (
    SELECT o.record_id, o.created_at, c.id, c.registry_id, c.number_key, c.publication_date
      FROM cand c JOIN own o ON o.registry_id = c.registry_id AND o.applicant_key = c.applicant_key AND o.en = c.en
     WHERE c.number_key IS DISTINCT FROM o.number_key
    UNION ALL
    SELECT o.record_id, o.created_at, c.id, c.registry_id, c.number_key, c.publication_date
      FROM cand c JOIN own o ON o.registry_id = c.registry_id AND o.applicant_key = c.applicant_key AND o.ar = c.ar
     WHERE c.number_key IS DISTINCT FROM o.number_key
  )
  SELECT DISTINCT ON (p.registry_id, p.number_key) p.record_id, p.id, p.registry_id, p.number_key, p.publication_date
    FROM pair p
   ORDER BY p.registry_id, p.number_key, p.publication_date DESC, p.created_at
$$;

COMMIT;
