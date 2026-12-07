-- 0168 — An applicant's name read with a broken "لا" is still the same applicant
-- Founder, 7 Dec 2026, on staging: the staff's wording search shows his three "Oro Selekt" applications, the one of
-- issue 355 with the applicant stored as "واحات ل?ستثمار ش.ذ.م.م" where issues 329 and 340 give "واحات للاستثمار
-- ش.ذ.م.م". The file of issue 355 draws the joined letters lam-alef as one shape whose letters its text does not
-- give, and the reading kept a "?" in their place. So the owner's "other applications of the same mark" (0165) did
-- not offer that number: the names differed.
-- Here, for comparing applicants only: a "?" (or the sign U+FFFD) that stands beside an Arabic letter is read as
-- "لا". The name as stored and shown is not changed (a name as printed is never rewritten here), and the reading
-- itself is not corrected by this migration: that needs the file of issue 355 and is reported to the Founder.
BEGIN;

DROP INDEX watch.published_mark_applicant_fold;

CREATE OR REPLACE FUNCTION watch.fn_applicant_key(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT NULLIF(replace(watch.fn_name_fold(
           regexp_replace(regexp_replace(p, '[?�](?=[؀-ۿ])', 'لا', 'g'), '(?<=[؀-ۿ])[?�]', 'لا', 'g')), ' ', ''), '')
$$;

CREATE INDEX published_mark_applicant_fold ON watch.published_mark (registry_id, watch.fn_applicant_key(applicant_name)) WHERE applicant_name IS NOT NULL;

COMMIT;
