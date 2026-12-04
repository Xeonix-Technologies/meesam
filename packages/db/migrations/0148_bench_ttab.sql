-- 0148: the test bench takes a second public set, the decisions of the US Trademark Trial and Appeal Board (TTAB;
-- USPTO bulk data, public domain), as the Founder agreed on 4 Dec 2026. Each opposition or cancellation the board decided
-- on its merits gives one pair: the plaintiff's mark and the defendant's, "should alert" where the board sustained the
-- opposition (or granted the cancellation) and "should not alert" where it dismissed (denied) it. A weaker source than the
-- Brazilian set: the board may decide on grounds other than the likeness of the marks (the goods, descriptiveness,
-- fraud), so its pairs are scored and shown apart. A row now carries its own expected answer; a set's load runs on the
-- worker file by file (watch.bench_import_file).
BEGIN;

ALTER TABLE watch.bench_pair DROP CONSTRAINT bench_pair_source_check;
ALTER TABLE watch.bench_pair ADD CONSTRAINT bench_pair_source_check CHECK (source IN ('lead', 'cmad', 'ttab'));

CREATE OR REPLACE FUNCTION watch.fn_bench_import_request(p_set text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_set NOT IN ('cmad', 'ttab') THEN RAISE EXCEPTION 'unknown set' USING ERRCODE = '22023'; END IF;
  PERFORM platform.enqueue_job('watch.bench_import', jsonb_build_object('set', p_set), now(), 'watch.bench_import:' || p_set || ':' || to_char(now(), 'YYYYMMDDHH24MI'));
END $$;

-- rows of a public set: {ref, a, b, a_classes, b_classes, a_image_key, b_image_key, note, expected}; expected defaults to "alert"
CREATE OR REPLACE FUNCTION watch.fn_bench_import_rows(p_source text, p_rows jsonb) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  IF p_source NOT IN ('cmad', 'ttab') THEN RAISE EXCEPTION 'unknown set' USING ERRCODE = '22023'; END IF;
  INSERT INTO watch.bench_pair (source, ref, a_text, b_text, a_classes, b_classes, a_image_key, b_image_key, expected, note)
  SELECT p_source, left(r ->> 'ref', 120), r -> 'a', r -> 'b',
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'a_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'b_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         r ->> 'a_image_key', r ->> 'b_image_key', COALESCE(r ->> 'expected', 'alert'), left(r ->> 'note', 300)
    FROM jsonb_array_elements(p_rows) r
   WHERE r ->> 'ref' IS NOT NULL AND jsonb_typeof(r -> 'a') = 'object' AND jsonb_typeof(r -> 'b') = 'object' AND r -> 'a' <> '{}' AND r -> 'b' <> '{}'
     AND COALESCE(r ->> 'expected', 'alert') IN ('alert', 'no_alert')
  ON CONFLICT (source, ref) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;

COMMIT;
