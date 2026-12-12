-- 0208: the page of a notice too (Founder, 12 Dec 2026: "add related pages in issues 350 and 332"). A notice about an
-- account's trademark (registration, renewal and the like) now opens like a mark: the worker cuts the page(s) the
-- notice is printed on (`published_notice.source.page_key`) and the account that has the notice on its Publications
-- list opens them. The notice line also carries the trademark's own name, and a notice is listed only for a trademark
-- that is active and not removed, like the account's own marks.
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
    SELECT m.issue_id, 'alert'::text AS kind, m.id AS mark_id, NULL::uuid AS notice_id, m.application_no, m.mark_text ->> 'en' AS en, m.mark_text ->> 'ar' AS ar, NULL::text AS part,
           m.extraction ->> 'file' AS file, m.extraction ->> 'page' AS page
      FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark m ON m.id = c.published_mark_id
     WHERE a.account_id = platform.current_account_id()
    UNION
    SELECT m.issue_id, 'own', m.id, NULL::uuid, m.application_no, m.mark_text ->> 'en', m.mark_text ->> 'ar', NULL, m.extraction ->> 'file', m.extraction ->> 'page'
      FROM core.v_record_access v
      JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL AND r.activated_at IS NOT NULL
      JOIN watch.published_mark m ON m.registry_id = r.registry_id AND m.verify_state <> 'ai_extracted'
           AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
     WHERE v.account_id = platform.current_account_id()
    UNION
    SELECT n.issue_id, 'notice', NULL::uuid, n.id, n.application_no, r.mark_text ->> 'en', r.mark_text ->> 'ar', n.part, n.source ->> 'file', n.source ->> 'page'
      FROM watch.record_news rn JOIN watch.published_notice n ON n.id = rn.notice_id
      JOIN core.record r ON r.id = rn.record_id AND r.removed_at IS NULL AND r.activated_at IS NOT NULL
     WHERE rn.account_id = platform.current_account_id())
  SELECT iss.id, iss.code, iss.name, iss.issue_no, iss.published_on, iss.until, (iss.until >= current_date) IS TRUE, iss.location,
         COALESCE((SELECT jsonb_agg(jsonb_build_object('kind', it.kind, 'mark', it.mark_id, 'notice', it.notice_id, 'no', it.application_no, 'en', it.en, 'ar', it.ar, 'part', it.part, 'file', it.file, 'page', it.page)
                                    ORDER BY it.kind DESC, it.application_no) FROM it WHERE it.issue_id = iss.id), '[]'::jsonb)
    FROM iss
   WHERE platform.current_account_id() IS NOT NULL
     AND ((iss.until >= current_date) IS TRUE OR EXISTS (SELECT 1 FROM it WHERE it.issue_id = iss.id))
   ORDER BY iss.published_on DESC NULLS LAST, iss.issue_no DESC
   LIMIT 500
$$;


-- the worker records where it kept the cut page(s) of a notice
CREATE FUNCTION watch.fn_notice_page_set(p_notice_id uuid, p_key text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  UPDATE watch.published_notice SET source = source || jsonb_build_object('page_key', p_key) WHERE id = p_notice_id AND length(p_key) BETWEEN 1 AND 400 AND p_key !~ '\s'
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_notice_page_set(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_notice_page_set(uuid, text) TO meesam_worker;

-- The key of the cut page(s) of one notice, for the account that has it on its Publications list; NULL while the
-- worker cuts them (asked here, this notice only).
CREATE FUNCTION watch.fn_account_notice_page(p_notice_id uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE n record;
BEGIN
  IF platform.current_account_id() IS NULL OR p_notice_id IS NULL
     OR NOT EXISTS (SELECT 1 FROM watch.fn_account_issues() x, jsonb_array_elements(x.items) e WHERE e ->> 'notice' = p_notice_id::text) THEN
    RAISE EXCEPTION 'not on this account''s list' USING ERRCODE = '42501';
  END IF;
  SELECT pn.issue_id, pn.source ->> 'page_key' AS page_key, pn.source ->> 'page' AS page INTO n FROM watch.published_notice pn WHERE pn.id = p_notice_id;
  IF n.page_key IS NOT NULL THEN RETURN n.page_key; END IF;
  IF n.page ~ '^[0-9]+$' THEN
    PERFORM platform.enqueue_job('watch.mark_pages', jsonb_build_object('issue_id', n.issue_id, 'notice', p_notice_id), now(), 'watch.notice_pages:' || p_notice_id, 50::smallint);
  END IF;
  RETURN NULL;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_account_notice_page(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_account_notice_page(uuid) TO meesam_app;
