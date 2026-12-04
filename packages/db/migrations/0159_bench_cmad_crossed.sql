-- 0159 (Founder, 4 Dec 2026, "go"): pairs that should NOT alert for the Brazilian set, so that the picture levels (and
-- the words) can be set from what they catch against what they raise wrongly. Each CMAD pair that has both pictures is
-- crossed with the next one in a fixed shuffled order: the earlier mark (words and picture) of one refusal against the
-- later mark of another. Two unrelated Brazilian marks; a rare accidental likeness is possible and is part of the
-- measure. Staff only, never an alert.
INSERT INTO watch.bench_pair (source, ref, a_text, b_text, a_image_key, b_image_key, expected, note)
WITH c AS (
  SELECT ref, a_text, b_text, a_image_key, b_image_key, row_number() OVER (ORDER BY md5(ref)) AS k, count(*) OVER () AS n
    FROM watch.bench_pair
   WHERE source = 'cmad' AND expected = 'alert' AND a_image_key IS NOT NULL AND b_image_key IS NOT NULL)
SELECT 'cmad', left('x/' || x.ref || '/' || y.ref, 120), x.a_text, y.b_text, x.a_image_key, y.b_image_key, 'no_alert',
       'CMAD crossed: the earlier mark of one refusal against the later mark of another'
  FROM c x JOIN c y ON y.k = (x.k % x.n) + 1
 WHERE x.n > 1 AND x.a_image_key <> y.b_image_key
ON CONFLICT (source, ref) DO NOTHING;
