-- 0166 — The other applications of the same mark: the registry's own differences of print no longer hide one
-- Founder, 7 Dec 2026, on staging: Oro Selekt showed one other number, while "more than just one are certified and
-- one is in the latest bulletin". 0165 asked for the applicant's name letter for letter (spaces and letter case aside)
-- and for the same wording in both scripts. A registry prints one applicant with or without dots ("ش.ذ.م.م",
-- "ش ذ م م", "L.L.C", "LLC"), with one alef or another, and prints a mark's wording in one script in one issue and in
-- both in another. Now:
--   * the applicant: the same letters, whatever the dots, spaces, punctuation and Arabic letter forms
--     (watch.fn_name_fold, the fold the Figures page calls "same letters, different dots or spaces"). Different
--     company words still make a different name: that stays a person's decision (0132), not made here.
--   * the wording: the same in English or the same in Arabic is enough.
-- Still only from a number the account holds, never another applicant's marks (rule 13).
BEGIN;

CREATE FUNCTION watch.fn_applicant_key(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(replace(watch.fn_name_fold(p), ' ', ''), '')
$$;
CREATE INDEX published_mark_applicant_fold ON watch.published_mark (registry_id, watch.fn_applicant_key(applicant_name)) WHERE applicant_name IS NOT NULL;
DROP INDEX watch.published_mark_applicant_key;

CREATE OR REPLACE FUNCTION watch.fn_same_mark_pairs(p_account_id uuid, p_record_id uuid, p_mark_id uuid)
RETURNS TABLE (record_id uuid, mark_id uuid, registry_id uuid, number_key text, publication_date date)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT DISTINCT ON (m.registry_id, core.fn_number_key(m.application_no))
         r.id, m.id, m.registry_id, core.fn_number_key(m.application_no), m.publication_date
    FROM core.v_record_access v
    JOIN core.record r ON r.id = v.record_id AND r.removed_at IS NULL
    JOIN watch.published_mark own ON own.registry_id = r.registry_id AND own.verify_state <> 'ai_extracted'
         AND core.fn_number_key(own.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
         AND watch.fn_applicant_key(own.applicant_name) IS NOT NULL
         AND COALESCE(own.mark_text_norm ->> 'en', '') || COALESCE(own.mark_text_norm ->> 'ar', '') <> ''
    JOIN watch.published_mark m ON m.registry_id = own.registry_id AND m.applicant_name IS NOT NULL
         AND watch.fn_applicant_key(m.applicant_name) = watch.fn_applicant_key(own.applicant_name)
         AND ((m.mark_text_norm ->> 'en') = (own.mark_text_norm ->> 'en') OR (m.mark_text_norm ->> 'ar') = (own.mark_text_norm ->> 'ar'))
         AND m.verify_state <> 'ai_extracted' AND core.fn_number_key(m.application_no) IS NOT NULL
         AND core.fn_number_key(m.application_no) IS DISTINCT FROM core.fn_number_key(own.application_no)
   WHERE v.account_id = p_account_id
     AND (p_record_id IS NULL OR r.id = p_record_id) AND (p_mark_id IS NULL OR m.id = p_mark_id)
     AND (SELECT u.may_show FROM watch.reuse_register u WHERE u.registry_id = m.registry_id) IS TRUE
     AND NOT EXISTS (SELECT 1 FROM watch.same_mark_dismissed d
                      WHERE d.account_id = p_account_id AND d.registry_id = m.registry_id AND d.number_key = core.fn_number_key(m.application_no))
     AND NOT EXISTS (SELECT 1 FROM core.record r2
                      WHERE r2.registry_id = m.registry_id AND r2.removed_at IS NULL
                        AND core.fn_number_key(m.application_no) IN (core.fn_number_key(r2.application_no), core.fn_number_key(r2.registration_no))
                        AND core.fn_can_access(r2.id, p_account_id))
   ORDER BY m.registry_id, core.fn_number_key(m.application_no), m.publication_date DESC, r.created_at
$$;

CREATE OR REPLACE FUNCTION watch.fn_same_mark_tell(p_mark_id uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
DECLARE a record; p record; v_id uuid; n integer := 0;
BEGIN
  IF (SELECT i.past FROM watch.published_mark m JOIN watch.publication_issue i ON i.id = m.issue_id WHERE m.id = p_mark_id) IS NOT FALSE THEN RETURN 0; END IF;
  FOR a IN
    SELECT DISTINCT v.account_id
      FROM watch.published_mark m
      JOIN watch.published_mark own ON own.registry_id = m.registry_id AND own.applicant_name IS NOT NULL
           AND watch.fn_applicant_key(own.applicant_name) = watch.fn_applicant_key(m.applicant_name) AND own.id <> m.id
      JOIN core.record r ON r.registry_id = own.registry_id AND r.removed_at IS NULL
           AND core.fn_number_key(own.application_no) IN (core.fn_number_key(r.application_no), core.fn_number_key(r.registration_no))
      JOIN core.v_record_access v ON v.record_id = r.id AND v.account_id IS NOT NULL
     WHERE m.id = p_mark_id AND m.applicant_name IS NOT NULL
  LOOP
    SELECT * INTO p FROM watch.fn_same_mark_pairs(a.account_id, NULL, p_mark_id) LIMIT 1;
    CONTINUE WHEN NOT FOUND;
    INSERT INTO watch.record_news (record_id, account_id, registry_id, publication_date, part, number_key, mark_id, told)
    VALUES (p.record_id, a.account_id, p.registry_id, p.publication_date, 'same_mark', p.number_key, p.mark_id, true)
    ON CONFLICT (record_id, account_id, part, publication_date, number_key) DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NOT NULL THEN
      n := n + 1;
      INSERT INTO platform.notification (account_id, channel, kind, record_id, payload, dedupe_key)
      VALUES (a.account_id, 'in_app', 'registry_news', p.record_id,
              jsonb_build_object('news_id', v_id, 'part', 'same_mark', 'registry_id', p.registry_id, 'publication_date', p.publication_date), 'registry_news:' || v_id);
    END IF;
    v_id := NULL;
  END LOOP;
  RETURN n;
END $$;

COMMIT;
