-- 0162 (Founder, 5 Dec 2026, on the UAE pairs page: "امآمريكية" for "الأمريكية"): the stored readings that still carry
-- the "لأ" → "مآ" fault fixed in the worker on 1 Dec 2026. A second reading keeps a mark already accepted (0120), so the
-- issues being read again would not have corrected them. Here the wording of each published mark is corrected in place
-- where the fault is unmistakable: the article "ال" followed by "أ" came out as "امآ", a sequence Arabic does not write
-- ("الأمريكية", "الألمانية", "الأليفة"). The wording before the correction is kept in the mark's extraction
-- (`text_before_0162`), so the change can be undone; names (applicant, agent) are not touched here, because the staff's
-- decisions on agent names are kept by the name as printed. A changed wording is compared again by the watch (the usual
-- trigger), as a second reading would do. Unanswered "two scripts" pairs and undecided word pairs built from the faulty
-- wording are corrected or removed.
BEGIN;

UPDATE watch.published_mark m
   SET extraction = m.extraction || jsonb_build_object('text_before_0162', m.mark_text),
       mark_text = jsonb_set(m.mark_text, '{ar}', to_jsonb(replace(m.mark_text ->> 'ar', 'امآ', 'الأ')))
 WHERE m.mark_text ->> 'ar' LIKE '%امآ%';

UPDATE watch.label_pair l SET b_text = jsonb_set(l.b_text, '{ar}', to_jsonb(replace(l.b_text ->> 'ar', 'امآ', 'الأ')))
 WHERE l.answer IS NULL AND l.b_text ->> 'ar' LIKE '%امآ%';
UPDATE watch.label_pair l SET a_text = jsonb_set(l.a_text, '{ar}', to_jsonb(replace(l.a_text ->> 'ar', 'امآ', 'الأ')))
 WHERE l.answer IS NULL AND l.a_text ->> 'ar' LIKE '%امآ%';
DELETE FROM watch.word_equiv WHERE decided IS NULL AND arabic LIKE '%امآ%';

COMMIT;
