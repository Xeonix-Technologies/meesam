-- 0221: the two counts that grew with the size of the portfolio (Founder's test of 16 Dec 2026, scenario 8 step 9).
-- Measured on staging with 5,000 trademarks: the same-mark note 47 s on the Dashboard, the activation count 2.5 s on every page.
-- Both asked a question once per trademark (may this account reach it, is it ready). Each is now asked once for the account.
BEGIN;

-- 1. The other applications of the same mark. The numbers the account holds are read once (held); the published marks
--    that carry them once (own); each applicant's published marks once (cand), whatever the number of its marks the
--    account holds. What it lists is unchanged (0204, 0220).
CREATE OR REPLACE FUNCTION watch.fn_same_mark_pairs(p_account_id uuid, p_record_id uuid, p_mark_id uuid)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_id uuid, number_key text, publication_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp SET jit = off AS $$
  WITH held AS MATERIALIZED (
    SELECT r.id, r.registry_id, r.created_at, k.key
      FROM core.v_record_access v
      JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL
      CROSS JOIN LATERAL (VALUES (core.fn_number_key(r.application_no)), (core.fn_number_key(r.registration_no))) k(key)
     WHERE v.account_id = p_account_id AND k.key IS NOT NULL
  ), own AS MATERIALIZED (
    SELECT DISTINCT h.id AS record_id, h.created_at, o.registry_id, core.fn_number_key(o.application_no) AS number_key,
           watch.fn_applicant_key(COALESCE(o.applicant_read, o.applicant_name)) AS applicant_key,
           watch.fn_wording_key(o.mark_text_norm ->> 'en') AS en, watch.fn_wording_key(o.mark_text_norm ->> 'ar') AS ar
      FROM held h
      JOIN watch.published_mark o ON o.registry_id = h.registry_id AND o.application_no IS NOT NULL AND core.fn_number_key(o.application_no) = h.key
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
      JOIN watch.published_mark m ON m.registry_id = a.registry_id AND m.applicant_name IS NOT NULL
           AND watch.fn_applicant_key(COALESCE(m.applicant_read, m.applicant_name)) = a.applicant_key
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

-- 2. The activation counts shown beside the menu on every page. A trademark with no image is never ready (0105), and a
--    bulk import leaves thousands of them: the full check (certificate, numbers, corrections) is made only for the others.
CREATE OR REPLACE FUNCTION core.fn_activation_counts(OUT waiting integer, OUT ready integer, OUT in_basket integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
  SELECT count(*) FILTER (WHERE r.activation_requested_at IS NULL)::int,
         count(*) FILTER (WHERE CASE WHEN r.activation_requested_at IS NOT NULL OR r.mark_image_doc_id IS NULL THEN false
                                     ELSE core.fn_activation_ready(r.id) AND NOT core.fn_number_taken(r.id) END)::int,
         count(*) FILTER (WHERE r.activation_requested_at IS NOT NULL)::int
    FROM core.fn_my_inactive() h JOIN core.record r ON r.id = h
$$;

COMMIT;
