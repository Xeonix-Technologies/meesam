-- 0153: the picture test bench (Founder, 4 Dec 2026: "do point 2"). The Brazilian set's pictures (CMAD, imgs.rar on
-- Zenodo, CC BY 4.0) are stored in the publications bucket (bench/cmad/…), given their vectors by Meesam's own picture
-- service (as a trademark's picture is, 0143), and every pair with two pictures is scored by the same picture levels the
-- watch uses (engine_config.rules.picture), beside its words' score. Pairs refused for a picture alone (no wording on
-- one side) now come in too, as pictures only. Staff only; nothing here raises an alert.
BEGIN;

-- a picture's vectors, by its key in the publications bucket
CREATE TABLE watch.bench_image (
  key           text PRIMARY KEY,
  siglip        vector(768) NULL,
  siglip_engine text NULL,
  dino          vector(768) NULL,
  dino_engine   text NULL,
  phash         text NULL,
  failed        text NULL,              -- the picture service could not open it; not asked again
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE watch.bench_image ENABLE ROW LEVEL SECURITY;
CREATE POLICY bench_image_read ON watch.bench_image FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.bench_image TO meesam_staff, meesam_admin, meesam_worker;

ALTER TABLE watch.bench_result ADD COLUMN pic_band text NULL CHECK (pic_band IN ('very_high', 'high', 'medium', 'none')),
                               ADD COLUMN pic_siglip numeric NULL, ADD COLUMN pic_dino numeric NULL;
-- a pair scored by its pictures only has no word band
ALTER TABLE watch.bench_result ALTER COLUMN band DROP NOT NULL, ALTER COLUMN score DROP NOT NULL;
ALTER TABLE watch.bench_result DROP CONSTRAINT bench_result_band_check;
ALTER TABLE watch.bench_result ADD CONSTRAINT bench_result_band_check CHECK (band IS NULL OR band IN ('very_high', 'high', 'medium', 'low', 'none'));

-- the band two pictures reach by the watch's own levels (as watch.fn_compare_pictures, 0143); NULL below Medium
CREATE FUNCTION watch.fn_picture_band(p_s float8, p_d float8, p_same boolean, pic jsonb) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE
    WHEN p_same AND COALESCE(pic ->> 'same_file', 'true') = 'true' THEN 'very_high'
    WHEN p_s IS NOT NULL AND p_d IS NOT NULL THEN
      CASE WHEN p_s >= (pic #>> '{both,very_high,siglip}')::float8 AND p_d >= (pic #>> '{both,very_high,dino}')::float8 THEN 'very_high'
           WHEN p_s >= (pic #>> '{both,high,siglip}')::float8 AND p_d >= (pic #>> '{both,high,dino}')::float8 THEN 'high'
           WHEN p_s >= (pic #>> '{both,medium,siglip}')::float8 AND p_d >= (pic #>> '{both,medium,dino}')::float8 THEN 'medium' END
    WHEN p_s IS NOT NULL THEN
      CASE WHEN p_s >= (pic #>> '{siglip_alone,very_high}')::float8 THEN 'very_high' WHEN p_s >= (pic #>> '{siglip_alone,high}')::float8 THEN 'high'
           WHEN p_s >= (pic #>> '{siglip_alone,medium}')::float8 THEN 'medium' END
    WHEN p_d IS NOT NULL THEN
      CASE WHEN p_d >= (pic #>> '{dino_alone,very_high}')::float8 THEN 'very_high' WHEN p_d >= (pic #>> '{dino_alone,high}')::float8 THEN 'high'
           WHEN p_d >= (pic #>> '{dino_alone,medium}')::float8 THEN 'medium' END
  END
$$;

-- rows of a public set; a row may carry pictures (a_image_key, b_image_key), and a pair already held takes its pictures
CREATE OR REPLACE FUNCTION watch.fn_bench_import_rows(p_source text, p_rows jsonb) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  IF p_source NOT IN ('cmad', 'ttab') THEN RAISE EXCEPTION 'unknown set' USING ERRCODE = '22023'; END IF;
  INSERT INTO watch.bench_pair AS bp (source, ref, a_text, b_text, a_classes, b_classes, a_image_key, b_image_key, expected, note)
  SELECT p_source, left(r ->> 'ref', 120), COALESCE(r -> 'a', '{}'), COALESCE(r -> 'b', '{}'),
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'a_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'b_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         NULLIF(r ->> 'a_image_key', ''), NULLIF(r ->> 'b_image_key', ''), COALESCE(r ->> 'expected', 'alert'), left(r ->> 'note', 300)
    FROM jsonb_array_elements(p_rows) r
   WHERE r ->> 'ref' IS NOT NULL AND COALESCE(r ->> 'expected', 'alert') IN ('alert', 'no_alert')
     AND ((jsonb_typeof(r -> 'a') = 'object' AND jsonb_typeof(r -> 'b') = 'object' AND r -> 'a' <> '{}' AND r -> 'b' <> '{}')
          OR (NULLIF(r ->> 'a_image_key', '') IS NOT NULL AND NULLIF(r ->> 'b_image_key', '') IS NOT NULL))
  ON CONFLICT (source, ref) DO UPDATE SET a_image_key = COALESCE(EXCLUDED.a_image_key, bp.a_image_key), b_image_key = COALESCE(EXCLUDED.b_image_key, bp.b_image_key)
   WHERE EXCLUDED.a_image_key IS DISTINCT FROM bp.a_image_key OR EXCLUDED.b_image_key IS DISTINCT FROM bp.b_image_key;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

-- the pictures' load is asked by the lead; the worker does it
CREATE FUNCTION watch.fn_bench_pictures_request(p_set text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_set <> 'cmad' THEN RAISE EXCEPTION 'unknown set' USING ERRCODE = '22023'; END IF;
  PERFORM platform.enqueue_job('watch.bench_pictures', jsonb_build_object('set', p_set), now(), 'watch.bench_pictures:' || p_set || ':' || to_char(now(), 'YYYYMMDDHH24MI'), 200::smallint);
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_pictures_request(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_pictures_request(text) TO meesam_staff, meesam_admin;

-- the worker's side: pictures to store, pictures still without vectors, a picture's vectors
CREATE FUNCTION watch.fn_bench_image_add(p_keys text[]) RETURNS integer
LANGUAGE sql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  WITH ins AS (INSERT INTO watch.bench_image (key) SELECT DISTINCT k FROM unnest(p_keys) k WHERE k LIKE 'bench/%' ON CONFLICT DO NOTHING RETURNING 1)
  SELECT count(*)::int FROM ins
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_image_add(text[]) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_image_add(text[]) TO meesam_worker;

CREATE FUNCTION watch.fn_bench_images_pending(p_dino boolean, p_limit integer)
RETURNS TABLE (key text, need_siglip boolean, need_dino boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  SELECT i.key, i.siglip IS NULL, p_dino AND i.dino IS NULL FROM watch.bench_image i
   WHERE i.failed IS NULL AND (i.siglip IS NULL OR (p_dino AND i.dino IS NULL))
   ORDER BY i.created_at, i.key LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 100), 500))
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_images_pending(boolean, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_images_pending(boolean, integer) TO meesam_worker;

CREATE FUNCTION watch.fn_bench_image_set(p_key text, p_model text, p_vector text, p_engine text, p_phash text, p_failed text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
BEGIN
  IF p_failed IS NOT NULL THEN UPDATE watch.bench_image SET failed = left(p_failed, 200), updated_at = now() WHERE key = p_key; RETURN; END IF;
  IF p_model = 'siglip2' THEN
    UPDATE watch.bench_image SET siglip = p_vector::vector, siglip_engine = p_engine, phash = COALESCE(p_phash, phash), updated_at = now() WHERE key = p_key;
  ELSIF p_model = 'dinov3' THEN
    UPDATE watch.bench_image SET dino = p_vector::vector, dino_engine = p_engine, phash = COALESCE(p_phash, phash), updated_at = now() WHERE key = p_key;
  ELSE RAISE EXCEPTION 'unknown model' USING ERRCODE = '22023';
  END IF;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_image_set(text, text, text, text, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_image_set(text, text, text, text, text, text) TO meesam_worker;

-- what the page shows about the pictures: held, with vectors, failed
CREATE FUNCTION watch.fn_bench_images_state() RETURNS TABLE (held integer, ready integer, failed integer)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  SELECT count(*)::int, (count(*) FILTER (WHERE siglip IS NOT NULL))::int, (count(*) FILTER (WHERE failed IS NOT NULL))::int FROM watch.bench_image
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_images_state() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_images_state() TO meesam_staff, meesam_admin, meesam_worker;

-- a scoring: the words (as 0146) and, where both pictures have vectors of the same engine, the pictures; the summary adds,
-- per source and answer, the pairs with pictures, their picture bands, and how many the words or the pictures caught
CREATE OR REPLACE FUNCTION watch.fn_bench_run_do(p_run uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE cfg watch.engine_config; th watch.threshold; s jsonb; pic jsonb;
BEGIN
  UPDATE watch.bench_run SET status = 'running' WHERE id = p_run AND status = 'queued';
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  SELECT * INTO th FROM watch.threshold WHERE scope = 'global' ORDER BY version DESC LIMIT 1;
  pic := cfg.rules -> 'picture';
  INSERT INTO watch.bench_result (run_id, pair_id, band, score, reasons)
  SELECT p_run, p.id,
         CASE WHEN m.best >= th.band_very_high THEN 'very_high' WHEN m.best >= th.band_high THEN 'high' WHEN m.best >= th.band_medium THEN 'medium' WHEN m.best >= th.floor THEN 'low' ELSE 'none' END,
         round(m.best, 4), m.reasons
    FROM watch.bench_pair p CROSS JOIN LATERAL watch.fn_text_match(p.a_norm, p.b_norm, cfg.rules) m
   WHERE p.a_norm IS NOT NULL AND p.b_norm IS NOT NULL AND p.a_norm <> '{}' AND p.b_norm <> '{}';
  IF pic IS NOT NULL THEN
    WITH v AS (
      SELECT p.id AS pair_id,
             CASE WHEN ia.siglip IS NOT NULL AND ib.siglip IS NOT NULL AND ia.siglip_engine = ib.siglip_engine THEN 1 - (ia.siglip <=> ib.siglip) END AS s,
             CASE WHEN ia.dino IS NOT NULL AND ib.dino IS NOT NULL AND ia.dino_engine = ib.dino_engine THEN 1 - (ia.dino <=> ib.dino) END AS d,
             COALESCE(ia.phash = ib.phash, false) AS same
        FROM watch.bench_pair p JOIN watch.bench_image ia ON ia.key = p.a_image_key JOIN watch.bench_image ib ON ib.key = p.b_image_key
       WHERE ia.failed IS NULL AND ib.failed IS NULL AND (ia.siglip IS NOT NULL OR ia.dino IS NOT NULL) AND (ib.siglip IS NOT NULL OR ib.dino IS NOT NULL))
    INSERT INTO watch.bench_result (run_id, pair_id, pic_band, pic_siglip, pic_dino)
    SELECT p_run, v.pair_id, COALESCE(watch.fn_picture_band(v.s, v.d, v.same, pic), 'none'), round(v.s::numeric, 4), round(v.d::numeric, 4) FROM v WHERE v.s IS NOT NULL OR v.d IS NOT NULL OR v.same
    ON CONFLICT (run_id, pair_id) DO UPDATE SET pic_band = EXCLUDED.pic_band, pic_siglip = EXCLUDED.pic_siglip, pic_dino = EXCLUDED.pic_dino;
  END IF;
  SELECT jsonb_object_agg(k, v) INTO s FROM (
    SELECT p.source || ':' || p.expected AS k,
           jsonb_build_object('pairs', count(*) FILTER (WHERE r.band IS NOT NULL),
                              'alerted', count(*) FILTER (WHERE r.band IN ('very_high', 'high', 'medium')),
                              'very_high', count(*) FILTER (WHERE r.band = 'very_high'), 'high', count(*) FILTER (WHERE r.band = 'high'),
                              'medium', count(*) FILTER (WHERE r.band = 'medium'), 'low', count(*) FILTER (WHERE r.band = 'low'),
                              'none', count(*) FILTER (WHERE r.band = 'none'),
                              'pic_pairs', count(*) FILTER (WHERE r.pic_band IS NOT NULL),
                              'pic_alerted', count(*) FILTER (WHERE r.pic_band IN ('very_high', 'high', 'medium')),
                              'pic_very_high', count(*) FILTER (WHERE r.pic_band = 'very_high'), 'pic_high', count(*) FILTER (WHERE r.pic_band = 'high'),
                              'pic_medium', count(*) FILTER (WHERE r.pic_band = 'medium'), 'pic_none', count(*) FILTER (WHERE r.pic_band = 'none'),
                              'all_pairs', count(*),
                              'either_alerted', count(*) FILTER (WHERE r.band IN ('very_high', 'high', 'medium') OR r.pic_band IN ('very_high', 'high', 'medium'))) AS v
      FROM watch.bench_result r JOIN watch.bench_pair p ON p.id = r.pair_id WHERE r.run_id = p_run GROUP BY p.source, p.expected) x;
  UPDATE watch.bench_run SET status = 'done', config = cfg.version, summary = COALESCE(s, '{}'), finished_at = now(),
         pairs = (SELECT count(*) FROM watch.bench_result WHERE run_id = p_run)
   WHERE id = p_run;
  DELETE FROM watch.bench_result r USING watch.bench_run b WHERE b.id = r.run_id
     AND b.id NOT IN (SELECT id FROM watch.bench_run ORDER BY created_at DESC LIMIT 5);
  RETURN s;
END $$;

COMMIT;
