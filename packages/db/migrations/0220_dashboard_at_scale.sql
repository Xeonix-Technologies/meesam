-- 0220 (Founder, 16 Dec 2026, scenario 8 step 9: the Dashboard took about two minutes with 5,000 trademarks, then
-- answered "upstream error"; the log named the note "other applications of the same mark" as the part that did not finish).
-- Cause: two notes on the Dashboard matched trademarks to published marks by "the number's key is one of (the record's
-- application number, its registration number)". Written that way PostgreSQL cannot use the indexes on the number's key
-- (they are partial: WHERE application_no IS NOT NULL, and a two-way IN on other columns is an OR), so every trademark of
-- the account read every published mark of its registry, and every published mark read every trademark. Unnoticed with
-- ten trademarks; minutes with thousands.
-- Fix: the same matches, written so the indexes serve them (one equality per number, with the IS NOT NULL the index
-- asks for), and the two indexes that were missing. What the functions return does not change.
BEGIN;

CREATE INDEX IF NOT EXISTS record_registration_key ON core.record (registry_id, core.fn_number_key(registration_no)) WHERE registration_no IS NOT NULL;
CREATE INDEX IF NOT EXISTS published_mark_registry_application_key ON watch.published_mark (registry_id, core.fn_number_key(application_no)) WHERE application_no IS NOT NULL;

CREATE OR REPLACE FUNCTION watch.fn_same_mark_pairs(p_account_id uuid, p_record_id uuid, p_mark_id uuid)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_id uuid, number_key text, publication_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT DISTINCT ON (m.registry_id, core.fn_number_key(m.application_no))
         r.id, m.id, m.registry_id, core.fn_number_key(m.application_no), m.publication_date
    FROM core.v_record_access v
    JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL
    -- the published mark(s) that carry the record's own number: one index lookup per number, never a read of the registry
    JOIN LATERAL (
      SELECT o.id FROM watch.published_mark o
       WHERE o.registry_id = r.registry_id AND o.application_no IS NOT NULL AND r.application_no IS NOT NULL
         AND core.fn_number_key(o.application_no) = core.fn_number_key(r.application_no)
      UNION
      SELECT o.id FROM watch.published_mark o
       WHERE o.registry_id = r.registry_id AND o.application_no IS NOT NULL AND r.registration_no IS NOT NULL
         AND core.fn_number_key(o.application_no) = core.fn_number_key(r.registration_no)
    ) mine ON true
    JOIN watch.published_mark own ON own.id = mine.id AND own.registry_id = r.registry_id AND own.verify_state <> 'ai_extracted'
         AND watch.fn_applicant_key(COALESCE(own.applicant_read, own.applicant_name)) IS NOT NULL
         AND COALESCE(own.mark_text_norm ->> 'en', '') || COALESCE(own.mark_text_norm ->> 'ar', '') <> ''
    JOIN watch.published_mark m ON m.registry_id = own.registry_id AND m.applicant_name IS NOT NULL
         AND watch.fn_applicant_key(COALESCE(m.applicant_read, m.applicant_name)) = watch.fn_applicant_key(COALESCE(own.applicant_read, own.applicant_name))
         AND (watch.fn_wording_key(m.mark_text_norm ->> 'en') = watch.fn_wording_key(own.mark_text_norm ->> 'en')
              OR watch.fn_wording_key(m.mark_text_norm ->> 'ar') = watch.fn_wording_key(own.mark_text_norm ->> 'ar'))
         AND m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
         AND core.fn_number_key(m.application_no) IS DISTINCT FROM core.fn_number_key(own.application_no)
   WHERE v.account_id = p_account_id
     AND (p_record_id IS NULL OR r.id = p_record_id) AND (p_mark_id IS NULL OR m.id = p_mark_id)
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
     AND NOT EXISTS (SELECT 1 FROM watch.same_mark_dismissed d
                      WHERE d.account_id = p_account_id AND d.registry_id = m.registry_id AND d.number_key = core.fn_number_key(m.application_no))
     AND NOT EXISTS (SELECT 1 FROM core.record x
                      WHERE x.registry_id = m.registry_id AND x.application_no IS NOT NULL
                        AND core.fn_number_key(x.application_no) = core.fn_number_key(m.application_no)
                        AND x.removed_at IS NULL AND core.fn_can_access(x.id, p_account_id))
     AND NOT EXISTS (SELECT 1 FROM core.record x
                      WHERE x.registry_id = m.registry_id AND x.registration_no IS NOT NULL
                        AND core.fn_number_key(x.registration_no) = core.fn_number_key(m.application_no)
                        AND x.removed_at IS NULL AND core.fn_can_access(x.id, p_account_id))
   ORDER BY m.registry_id, core.fn_number_key(m.application_no), m.publication_date DESC, r.created_at
$$;

CREATE OR REPLACE FUNCTION watch.fn_agent_marks()
RETURNS TABLE (mark_id uuid, registry_code text, application_no text, mark_text_ar text, mark_text_en text, classes smallint[], publication_date date, issue_no text,
               applicant text, filing_date date, goods text, agent_name text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT DISTINCT ON (m.registry_id, core.fn_number_key(m.application_no))
         m.id, g.code::text, m.application_no, NULLIF(btrim(m.mark_text ->> 'ar'), ''), NULLIF(btrim(m.mark_text ->> 'en'), ''), m.classes, m.publication_date, i.issue_no::text,
         m.applicant_name, CASE WHEN m.extraction ->> 'filing_date' ~ '^\d{4}-\d{2}-\d{2}$' THEN (m.extraction ->> 'filing_date')::date END,
         NULLIF(btrim(left(m.extraction ->> 'goods', 4000)), ''), m.agent_name
    FROM watch.agent_link l
    JOIN core.account a ON a.id = l.account_id AND a.kind = 'agency_office'
    JOIN registry.registry g ON g.id = l.registry_id
    JOIN watch.published_mark m ON m.registry_id = l.registry_id AND m.agent_name IS NOT NULL AND watch.fn_agent_key(m.agent_name) = l.agent_key
    JOIN watch.publication_issue i ON i.id = m.issue_id
   WHERE l.account_id = platform.current_account_id() AND l.removed_at IS NULL
     AND m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = l.registry_id) IS TRUE
     AND NOT EXISTS (SELECT 1 FROM core.record x
                      WHERE x.registry_id = m.registry_id AND x.application_no IS NOT NULL
                        AND core.fn_number_key(x.application_no) = core.fn_number_key(m.application_no)
                        AND x.removed_at IS NULL AND core.fn_can_access(x.id, platform.current_account_id()))
     AND NOT EXISTS (SELECT 1 FROM core.record x
                      WHERE x.registry_id = m.registry_id AND x.registration_no IS NOT NULL
                        AND core.fn_number_key(x.registration_no) = core.fn_number_key(m.application_no)
                        AND x.removed_at IS NULL AND core.fn_can_access(x.id, platform.current_account_id()))
   ORDER BY m.registry_id, core.fn_number_key(m.application_no), m.publication_date DESC
$$;

ANALYZE core.record;

COMMIT;
