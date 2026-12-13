-- 0212: a trademark's own publication page among its documents (Founder, 13 Dec 2026: "add the publication page that
-- has oro selekt in it, and keep it with the documents page since we already has it"). The page the registry printed
-- the mark on is listed on the trademark's Documents tab and opens the cut page Meesam already keeps
-- (`watch.fn_account_mark_page`); nothing is copied into the vault and the record is not changed (rule 13: published
-- and entered are matched, never merged). The list follows `watch.fn_account_issues()`, so it is given only for an
-- active trademark the account can see, at a source shown to accounts and where the re-use register allows showing.
BEGIN;

CREATE FUNCTION watch.fn_record_publication_pages(p_record_id uuid)
RETURNS TABLE (mark_id uuid, issue_no text, published_on date, page text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT (e ->> 'mark')::uuid, x.issue_no, x.published_on, e ->> 'page'
    FROM core.v_record_access v
    JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL AND r.activated_at IS NOT NULL
    JOIN registry.registry g ON g.id = r.registry_id
    CROSS JOIN watch.fn_account_issues() x
    CROSS JOIN LATERAL jsonb_array_elements(x.items) e
   WHERE v.account_id = platform.current_account_id() AND v.record_id = p_record_id
     AND x.registry_code = g.code::text AND e ->> 'kind' = 'own'
     AND core.fn_number_key(e ->> 'no') IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
   ORDER BY x.published_on DESC NULLS LAST
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_record_publication_pages(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_record_publication_pages(uuid) TO meesam_app;

COMMIT;
