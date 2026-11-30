-- 0126 — What the bulletin gives the entry: the filing date, the last day to oppose, and the mark's picture
-- Founder, 30 Nov 2026, on trying the entry by number (0125): "filing dates should be in the bulletin"; "from the
-- dates in the bulletin, Meesam should recognize that this mark is past the opposition date, so should ask the
-- availability of the certificate"; "since we do have the image of the mark taken from the bulletin, shouldn't we
-- add it and ask to approve putting it or upload a better one".
--   * fn_published_for also returns the filing date as printed, the last day to oppose as the registry's rules give
--     it (rule 4: computed from the profile, never a literal), and whether a picture was cut out of the bulletin;
--   * fn_published_picture gives, for a trademark the caller can open, where the bulletin's picture of its own number
--     is kept, so that the account can take it as the mark's image or add a better one. The picture becomes the
--     mark's image only when a user says so (rule 13).
BEGIN;

DROP FUNCTION watch.fn_published_for(text, text);
CREATE FUNCTION watch.fn_published_for(p_registry_code text, p_number text)
RETURNS TABLE (mark_text_ar text, mark_text_en text, classes smallint[], publication_date date, issue_no text, goods text, applicant text, page integer,
               filing_date date, oppose_until date, has_picture boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT NULLIF(btrim(m.mark_text ->> 'ar'), ''), NULLIF(btrim(m.mark_text ->> 'en'), ''), m.classes, m.publication_date, i.issue_no::text,
         NULLIF(btrim(left(m.extraction ->> 'goods', 4000)), ''), m.applicant_name,
         CASE WHEN m.extraction ->> 'page' ~ '^\d+$' THEN (m.extraction ->> 'page')::int END,
         CASE WHEN m.extraction ->> 'filing_date' ~ '^\d{4}-\d{2}-\d{2}$' THEN (m.extraction ->> 'filing_date')::date END,
         watch.fn_opposition_deadline(m.registry_id, m.publication_date),
         m.extraction ? 'image_key'
    FROM watch.published_mark m
    JOIN registry.registry g ON g.id = m.registry_id
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE platform.current_account_id() IS NOT NULL
     AND g.code = upper(btrim(p_registry_code))
     AND core.fn_number_key(p_number) IS NOT NULL
     AND core.fn_number_key(m.application_no) = core.fn_number_key(p_number)
     AND m.verify_state <> 'ai_extracted'
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = g.id) IS TRUE
   ORDER BY m.publication_date DESC LIMIT 1
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_published_for(text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_published_for(text, text) TO meesam_app;

CREATE FUNCTION watch.fn_published_picture(p_record_id uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT m.extraction ->> 'image_key'
    FROM core.record r
    JOIN watch.published_mark m ON m.registry_id = r.registry_id AND core.fn_number_key(m.application_no) = core.fn_number_key(r.application_no)
   WHERE r.id = p_record_id AND r.removed_at IS NULL AND core.fn_number_key(r.application_no) IS NOT NULL
     AND core.fn_can_access(r.id, platform.current_account_id())
     AND m.verify_state <> 'ai_extracted' AND m.extraction ? 'image_key'
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = r.registry_id) IS TRUE
   ORDER BY m.publication_date DESC LIMIT 1
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_published_picture(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_published_picture(uuid) TO meesam_app;

COMMIT;
