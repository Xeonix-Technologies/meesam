-- 0206: the Publications page is narrowed (Founder ruling 12 Dec 2026: "should be narrow"; option C; "only show which
-- page the mark is on"). An account no longer sees every issue Meesam holds of a source shown to accounts, and no
-- longer downloads the registry's file from Meesam. It sees:
--   * the current issues: those still inside the opposition period the registry's profile gives (rule 4; where the
--     period is not verified an issue is never "current");
--   * any older issue that concerns the account: one of its active trademarks is printed in it, one of its watch
--     alerts comes from it, or a notice about one of its trademarks is in it;
-- and, for what concerns it, the file and the page where the mark is, to be looked up in the registry's own publication.
-- Still only for a source the watch operations lead has switched on, an issue he has not left out, and a registry the
-- re-use register allows showing. Not a search: the items are the account's own (rule 13).
CREATE FUNCTION watch.fn_account_issues()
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
    SELECT m.issue_id, 'alert'::text AS kind, m.application_no, m.mark_text ->> 'en' AS en, m.mark_text ->> 'ar' AS ar, NULL::text AS part,
           m.extraction ->> 'file' AS file, m.extraction ->> 'page' AS page
      FROM watch.alert a JOIN watch.candidate c ON c.id = a.candidate_id JOIN watch.published_mark m ON m.id = c.published_mark_id
     WHERE a.account_id = platform.current_account_id()
    UNION
    SELECT m.issue_id, 'own', m.application_no, m.mark_text ->> 'en', m.mark_text ->> 'ar', NULL, m.extraction ->> 'file', m.extraction ->> 'page'
      FROM core.v_record_access v
      JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL AND r.activated_at IS NOT NULL
      JOIN watch.published_mark m ON m.registry_id = r.registry_id AND m.verify_state <> 'ai_extracted'
           AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
     WHERE v.account_id = platform.current_account_id()
    UNION
    SELECT n.issue_id, 'notice', n.application_no, NULL, NULL, n.part, n.source ->> 'file', n.source ->> 'page'
      FROM watch.record_news rn JOIN watch.published_notice n ON n.id = rn.notice_id
     WHERE rn.account_id = platform.current_account_id())
  SELECT iss.id, iss.code, iss.name, iss.issue_no, iss.published_on, iss.until, (iss.until >= current_date) IS TRUE, iss.location,
         COALESCE((SELECT jsonb_agg(jsonb_build_object('kind', it.kind, 'no', it.application_no, 'en', it.en, 'ar', it.ar, 'part', it.part, 'file', it.file, 'page', it.page)
                                    ORDER BY it.kind DESC, it.application_no) FROM it WHERE it.issue_id = iss.id), '[]'::jsonb)
    FROM iss
   WHERE platform.current_account_id() IS NOT NULL
     AND ((iss.until >= current_date) IS TRUE OR EXISTS (SELECT 1 FROM it WHERE it.issue_id = iss.id))
   ORDER BY iss.published_on DESC NULLS LAST, iss.issue_no DESC
   LIMIT 500
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_account_issues() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_account_issues() TO meesam_app;

-- The whole file is no longer handed to an account: the web's download route is removed with this migration
-- (watch.fn_shared_issue_file stays for the tests of 0100 and 0101; nothing in the application calls it).
