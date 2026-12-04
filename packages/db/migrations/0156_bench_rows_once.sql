-- 0156: the Brazilian set repeats some pairs (the same two process numbers on more than one line). One batch then
-- proposed the same pair twice and PostgreSQL refused it ("ON CONFLICT DO UPDATE command cannot affect row a second
-- time"), which stopped the picture load at its last step. A pair is now taken once per batch, its first line kept.
CREATE OR REPLACE FUNCTION watch.fn_bench_import_rows(p_source text, p_rows jsonb) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  IF p_source NOT IN ('cmad', 'ttab') THEN RAISE EXCEPTION 'unknown set' USING ERRCODE = '22023'; END IF;
  INSERT INTO watch.bench_pair AS bp (source, ref, a_text, b_text, a_classes, b_classes, a_image_key, b_image_key, expected, note)
  SELECT DISTINCT ON (left(r ->> 'ref', 120))
         p_source, left(r ->> 'ref', 120), COALESCE(r -> 'a', '{}'), COALESCE(r -> 'b', '{}'),
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'a_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'b_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         NULLIF(r ->> 'a_image_key', ''), NULLIF(r ->> 'b_image_key', ''), COALESCE(r ->> 'expected', 'alert'), left(r ->> 'note', 300)
    FROM jsonb_array_elements(p_rows) WITH ORDINALITY AS t(r, i)
   WHERE r ->> 'ref' IS NOT NULL AND COALESCE(r ->> 'expected', 'alert') IN ('alert', 'no_alert')
     AND ((jsonb_typeof(r -> 'a') = 'object' AND jsonb_typeof(r -> 'b') = 'object' AND r -> 'a' <> '{}' AND r -> 'b' <> '{}')
          OR (NULLIF(r ->> 'a_image_key', '') IS NOT NULL AND NULLIF(r ->> 'b_image_key', '') IS NOT NULL))
   ORDER BY left(r ->> 'ref', 120), i
  ON CONFLICT (source, ref) DO UPDATE SET a_image_key = COALESCE(EXCLUDED.a_image_key, bp.a_image_key), b_image_key = COALESCE(EXCLUDED.b_image_key, bp.b_image_key)
   WHERE EXCLUDED.a_image_key IS DISTINCT FROM bp.a_image_key OR EXCLUDED.b_image_key IS DISTINCT FROM bp.b_image_key;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
