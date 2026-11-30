-- 0125 — What the registry published about one number, for the entry of a trademark
-- Founder, 29 Nov 2026 ("easiness of filling the marks information after they add any mark"): when a signed-in
-- account types a registry and an application number while adding a trademark, Meesam proposes what the registry's
-- bulletin printed for that number (wording, classes, date of publication, goods where read). The account accepts
-- or changes each value on the review; what is saved is its own entry and the bulletin is shown as the source.
-- Rule 13 holds: the published data and the record stay apart, nothing is merged behind the user, and this is not
-- a search: one exact number at one registry, the latest publication, only where the re-use register allows showing.
BEGIN;

CREATE FUNCTION watch.fn_published_for(p_registry_code text, p_number text)
RETURNS TABLE (mark_text_ar text, mark_text_en text, classes smallint[], publication_date date, issue_no text, goods text, applicant text, page integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT NULLIF(btrim(m.mark_text ->> 'ar'), ''), NULLIF(btrim(m.mark_text ->> 'en'), ''), m.classes, m.publication_date, i.issue_no::text,
         NULLIF(btrim(left(m.extraction ->> 'goods', 4000)), ''), m.applicant_name,
         CASE WHEN m.extraction ->> 'page' ~ '^\d+$' THEN (m.extraction ->> 'page')::int END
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

COMMIT;
