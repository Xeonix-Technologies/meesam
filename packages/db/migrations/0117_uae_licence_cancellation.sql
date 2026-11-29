-- 0117 — The UAE bulletin's thirteenth part: cancellation of a licence
-- Found in bulletin 310 (2 to 18 January 2025), from the Founder's folder, 29 Nov 2026: besides the twelve parts
-- of bulletin 323 it carries "نموذج إعلان النشر عن الغاء الترخيص" (2 notices), on the same form as the changes.
-- No setting knew its title, so the part would have been left unread and named in the log. Checked against every
-- migration that writes the forms (0087, 0088): the other twelve parts of 310 are told as they are.
-- Its own labels: the line that names the mark, and the date the licence ended; the licensee and the date of
-- recording use labels the change forms already have. Both spellings of the first letter are taken.
-- Settings only. The notices are news about a mark already filed: linked and told as 0116 rules.
BEGIN;

UPDATE watch.publication_source s
   SET fetch_spec = jsonb_set(s.fetch_spec, '{read,forms}', (
         SELECT jsonb_agg(CASE
                  WHEN f ->> 'key' = 'change_of_mark' THEN jsonb_set(f, '{labels}', (f -> 'labels') || $l$[
                         {"label": "بطلب الغاء ترخيص العلامة التجارية :", "field": "mark"},
                         {"label": "بطلب إلغاء ترخيص العلامة التجارية :", "field": "mark"},
                         {"label": "تاريخ الغاء الترخيص", "field": "changed_on"},
                         {"label": "تاريخ إلغاء الترخيص", "field": "changed_on"}]$l$::jsonb)
                  ELSE f END ORDER BY ord)
                || $c$[{"key": "licence_cancellation", "like": "change_of_mark", "kind": "notices", "title": "^نموذجإعلانالنشرعن[اإ]لغاءالترخيص", "layout": "columns"}]$c$::jsonb
           FROM jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') WITH ORDINALITY AS x(f, ord)))
  FROM registry.registry g
 WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin' AND s.fetch_spec -> 'read' ->> 'method' = 'labels'
   AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') f WHERE f ->> 'key' = 'licence_cancellation');

COMMIT;
