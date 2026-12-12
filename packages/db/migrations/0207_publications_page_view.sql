-- 0207: the Publications page shows the page itself (Founder, 12 Dec 2026: "I thought the publications will show the
-- page that are in related"). 0206 named the file and the page number; an account now opens the bulletin page(s) on
-- which its own trademark, or the mark of one of its watch alerts, is printed: the pages the worker already cuts for
-- the reviewers (`extraction.page_key`, job `watch.mark_pages`), never the whole file. Only a mark that is on the
-- account's own Publications list can be opened. A notice has no cut page yet: it keeps its file and page number.
CREATE OR REPLACE FUNCTION watch.fn_account_issues()
RETURNS TABLE (id uuid, registry_code text, registry_name jsonb, issue_no text, published_on date, oppose_until date, is_current boolean, location text, items jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  WITH iss AS (
    SELECT i.id, g.code::text AS code, g.name, i.issue_no, i.published_on,
           watch.fn_opposition_deadline(s.registry_id, i.published_on) AS until,
           COALESCE(s.fetch_spec ->> 'manual_page', s.fetch_spec ->> 'url') AS location
      FROM watch.publication_issue i JOIN watch.publication_source s ON s.id = i.source_id JOIN registry.registry g ON g.id = s.registry_id
     WHERE s.shown_to_accounts AND s.active AND NOT i.hidden_from_accounts AND i.object_key IS NOT NULL AND i.object_key !~ '^_mail/'
       AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = s.registry_id) IS TRUE),
  it AS (
    SELECT m.issue_id, 'alert'::text AS kind, m.id AS mark_id, m.application_no, m.mark_text ->> 'en' AS en, m.mark_text ->> 'ar' AS ar, NULL::text AS part,
           m.extraction ->> 'file' AS file, m.extraction ->> 'page' AS page
      FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark m ON m.id = c.published_mark_id
     WHERE a.account_id = platform.current_account_id()
    UNION
    SELECT m.issue_id, 'own', m.id, m.application_no, m.mark_text ->> 'en', m.mark_text ->> 'ar', NULL, m.extraction ->> 'file', m.extraction ->> 'page'
      FROM core.v_record_access v
      JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL AND r.activated_at IS NOT NULL
      JOIN watch.published_mark m ON m.registry_id = r.registry_id AND m.verify_state <> 'ai_extracted'
           AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
     WHERE v.account_id = platform.current_account_id()
    UNION
    SELECT n.issue_id, 'notice', NULL::uuid, n.application_no, NULL, NULL, n.part, n.source ->> 'file', n.source ->> 'page'
      FROM watch.record_news rn JOIN watch.published_notice n ON n.id = rn.notice_id
     WHERE rn.account_id = platform.current_account_id())
  SELECT iss.id, iss.code, iss.name, iss.issue_no, iss.published_on, iss.until, (iss.until >= current_date) IS TRUE, iss.location,
         COALESCE((SELECT jsonb_agg(jsonb_build_object('kind', it.kind, 'mark', it.mark_id, 'no', it.application_no, 'en', it.en, 'ar', it.ar, 'part', it.part, 'file', it.file, 'page', it.page)
                                    ORDER BY it.kind DESC, it.application_no) FROM it WHERE it.issue_id = iss.id), '[]'::jsonb)
    FROM iss
   WHERE platform.current_account_id() IS NOT NULL
     AND ((iss.until >= current_date) IS TRUE OR EXISTS (SELECT 1 FROM it WHERE it.issue_id = iss.id))
   ORDER BY iss.published_on DESC NULLS LAST, iss.issue_no DESC
   LIMIT 500
$$;

-- The key of the cut page(s) of one mark, for the account that has this mark on its Publications list. Where the
-- pages are not cut yet, the cutting is asked of the worker (this mark only) and NULL is returned: the caller waits.
CREATE FUNCTION watch.fn_account_mark_page(p_mark_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE m record;
BEGIN
  IF platform.current_account_id() IS NULL OR p_mark_id IS NULL
     OR NOT EXISTS (SELECT 1 FROM watch.fn_account_issues() x, jsonb_array_elements(x.items) e WHERE e ->> 'mark' = p_mark_id::text) THEN
    RAISE EXCEPTION 'not on this account''s list' USING ERRCODE = '42501';
  END IF;
  SELECT pm.issue_id, pm.extraction ->> 'page_key' AS page_key, pm.extraction ->> 'page' AS page INTO m FROM watch.published_mark pm WHERE pm.id = p_mark_id;
  IF m.page_key IS NOT NULL THEN RETURN m.page_key; END IF;
  IF m.page ~ '^[0-9]+$' THEN
    PERFORM platform.enqueue_job('watch.mark_pages', jsonb_build_object('issue_id', m.issue_id, 'from_mark', p_mark_id, 'limit', 1), now(), 'watch.mark_pages:' || m.issue_id || ':' || p_mark_id, 50::smallint);
  END IF;
  RETURN NULL;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_account_mark_page(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_account_mark_page(uuid) TO meesam_app;
