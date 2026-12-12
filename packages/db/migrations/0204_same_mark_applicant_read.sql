-- 0204: the other applications of the same mark show the applicant's name as Meesam reads it, beside the print.
-- Founder, 12 Dec 2026 (scenario 5, step 11): a line printed "واحات ل?ستثمار" was listed with its "?" and nothing beside
-- it, although Meesam already reads it and matched the line by that reading. The print is never rewritten (rule 13):
-- the function now also gives `applicant_read`, which is set only for a reading in use ("no source, no correction", 0176).
DROP FUNCTION watch.fn_same_mark_others(uuid);
CREATE FUNCTION watch.fn_same_mark_others(p_record_id uuid DEFAULT NULL)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_code text, application_no text, mark_text_ar text, mark_text_en text, classes smallint[],
               publication_date date, issue_no text, applicant text, filing_date date, goods text, applicant_read text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT p.record_id, m.id, g.code::text, m.application_no, NULLIF(btrim(m.mark_text ->> 'ar'), ''), NULLIF(btrim(m.mark_text ->> 'en'), ''), m.classes,
         m.publication_date, i.issue_no::text, m.applicant_name,
         CASE WHEN m.extraction ->> 'filing_date' ~ '^\d{4}-\d{2}-\d{2}$' THEN (m.extraction ->> 'filing_date')::date END,
         NULLIF(btrim(left(m.extraction ->> 'goods', 4000)), ''),
         CASE WHEN m.applicant_read IS DISTINCT FROM m.applicant_name THEN NULLIF(btrim(m.applicant_read), '') END
    FROM watch.fn_same_mark_pairs(platform.current_account_id(), p_record_id, NULL) p
    JOIN watch.published_mark m ON m.id = p.mark_id
    JOIN registry.registry g ON g.id = m.registry_id
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE platform.current_account_id() IS NOT NULL
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_same_mark_others(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_same_mark_others(uuid) TO meesam_app;
