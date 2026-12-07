-- 0167 — A hyphen or a run of spaces in a printed wording is not a different mark
-- Founder, 7 Dec 2026: the UAE printed his mark as "Oro - Selekt" in issue 355 and as "Oro Selekt" before; neither
-- the staff's wording search nor "other applications of the same mark" (0165) found it. Cause: the normalised wording
-- turns every sign into a space and never joined the spaces, so "Oro - Selekt" was kept as "oro   selekt" (three
-- spaces), which is not "oro selekt".
--   1. the two normalisers join a run of spaces into one. Every wording stored from now on, a published mark's and a
--      trademark's, is right.
--   2. the published marks already stored with such a run are put right in place (the normalised form and its
--      phonetic key only: the printed wording is untouched, and nothing is compared again, so no alert is raised or
--      changed by this migration). Trademark records are not touched here: theirs is corrected at their next change.
--   3. "the same wording" for the other applications of the same mark is the same letters and digits whatever the
--      spaces (watch.fn_wording_key), so "Oro-Selekt", "Oro Selekt" and "OroSelekt" are one wording there.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_normalise_arabic(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT trim(regexp_replace(regexp_replace(
           translate(
             regexp_replace(p, '[ً-ْٰـ]', '', 'g'),   -- diacritics, superscript alef, tatweel
             'أإآؤئةى', 'اااويهي'),                                       -- hamza forms, taa marbuta, alef maqsura
           '[^؀-ۿ0-9 ]+', ' ', 'g'), ' {2,}', ' ', 'g'))
$$;

CREATE OR REPLACE FUNCTION watch.fn_normalise_latin(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT trim(regexp_replace(regexp_replace(lower(unaccent(p)), '[^a-z0-9 ]+', ' ', 'g'), ' {2,}', ' ', 'g'))
$$;

UPDATE watch.published_mark m
   SET (mark_text_norm, phonetic_key) = (SELECT n.norm, n.phonetic FROM watch.fn_normalise_mark(m.mark_text) n)
 WHERE (m.mark_text_norm ->> 'en') LIKE '%  %' OR (m.mark_text_norm ->> 'ar') LIKE '%  %';

CREATE FUNCTION watch.fn_wording_key(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(replace(p, ' ', ''), '')
$$;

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
         AND (watch.fn_wording_key(m.mark_text_norm ->> 'en') = watch.fn_wording_key(own.mark_text_norm ->> 'en')
              OR watch.fn_wording_key(m.mark_text_norm ->> 'ar') = watch.fn_wording_key(own.mark_text_norm ->> 'ar'))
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

COMMIT;
