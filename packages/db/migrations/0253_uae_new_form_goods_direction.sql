-- 0253 — MoET's form since 7 Dec 2026: the Arabic goods column is set from the right
-- Seen in the Founder's first reading on staging (issue 358, 25 Dec 2026): a line of the goods that ends with a
-- figure ("خدمات الاتصالات في الفئة 38") was read with the figure first. The English half of the form is set from
-- the left and its Arabic stands in it as runs; the Arabic column of the goods table is set from the right as a
-- whole. The reader is told which is which (`rtl` on a column); nothing else changes. Settings only.
BEGIN;

UPDATE watch.publication_source s
   SET fetch_spec = jsonb_set(s.fetch_spec, '{read,forms}', (
         SELECT jsonb_agg(CASE WHEN f ->> 'key' = 'accepted_2026'
                  THEN jsonb_set(f, '{pairs,table,columns}', (
                         SELECT jsonb_agg(CASE WHEN c ->> 'field' = 'goods' THEN c || '{"rtl": true}'::jsonb ELSE c END ORDER BY o)
                           FROM jsonb_array_elements(f -> 'pairs' -> 'table' -> 'columns') WITH ORDINALITY AS y(c, o)))
                  ELSE f END ORDER BY ord)
           FROM jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') WITH ORDINALITY AS x(f, ord))), updated_at = now()
  FROM registry.registry g
 WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin'
   AND EXISTS (SELECT 1 FROM jsonb_array_elements(s.fetch_spec -> 'read' -> 'forms') f WHERE f ->> 'key' = 'accepted_2026');

COMMIT;
