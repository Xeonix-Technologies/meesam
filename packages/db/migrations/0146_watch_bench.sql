-- 0146: the watch's test bench. Pairs of marks with the answer a person or an office gave (should alert / should not),
-- scored by the watch's own engine with its settings in force, so that every change of the levels is measured on real
-- cases instead of guessed (Founder, 3 Dec 2026: "strict first, then loosen from the real cases seen"). Staff only,
-- never shown to an account; nothing here raises an alert or touches a trademark.
--   • watch.bench_pair: a pair and its expected answer; added by the watch operations lead (his agents' cases, a
--     decision he knows) or loaded from a public set of decided conflicts (the Brazilian CMAD set, CC BY 4.0, credited
--     on the page);
--   • watch.bench_run / watch.bench_result: one scoring of all pairs with one engine_config version, run by the worker;
--     its summary counts, per source and expected answer, how many pairs reached each band.
-- Words only in this version; the pictures of a pair (bench_pair.a_image_key, b_image_key) are kept for the picture bench.
BEGIN;

CREATE TABLE watch.bench_pair (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source      text NOT NULL CHECK (source IN ('lead', 'cmad')),
  ref         text NULL,                       -- the source's own number for the pair (CMAD: the two process numbers)
  a_text      jsonb NOT NULL,                  -- {"en": …, "ar": …} the earlier mark
  b_text      jsonb NOT NULL,                  -- the later mark
  a_norm      jsonb NULL,
  b_norm      jsonb NULL,
  a_classes   smallint[] NOT NULL DEFAULT '{}',
  b_classes   smallint[] NOT NULL DEFAULT '{}',
  a_image_key text NULL,
  b_image_key text NULL,
  expected    text NOT NULL CHECK (expected IN ('alert', 'no_alert')),
  note        text NULL,
  added_by    uuid NULL REFERENCES core.app_user(id),
  created_at  timestamptz NOT NULL DEFAULT now(),
  UNIQUE (source, ref)
);
ALTER TABLE watch.bench_pair ENABLE ROW LEVEL SECURITY;
CREATE POLICY bench_pair_read ON watch.bench_pair FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.bench_pair TO meesam_staff, meesam_admin, meesam_worker;

CREATE FUNCTION watch.tg_bench_pair_norm() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  NEW.a_norm := (watch.fn_normalise_mark(NEW.a_text)).norm;
  NEW.b_norm := (watch.fn_normalise_mark(NEW.b_text)).norm;
  RETURN NEW;
END $$;
CREATE TRIGGER bench_pair_norm BEFORE INSERT OR UPDATE OF a_text, b_text ON watch.bench_pair FOR EACH ROW EXECUTE FUNCTION watch.tg_bench_pair_norm();

CREATE TABLE watch.bench_run (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  config       integer NULL,                   -- the engine_config version scored with
  status       text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'running', 'done', 'failed')),
  requested_by uuid NULL REFERENCES core.app_user(id),
  pairs        integer NOT NULL DEFAULT 0,
  summary      jsonb NULL,
  error        text NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  finished_at  timestamptz NULL
);
CREATE UNIQUE INDEX bench_run_one_active ON watch.bench_run ((true)) WHERE status IN ('queued', 'running');
ALTER TABLE watch.bench_run ENABLE ROW LEVEL SECURITY;
CREATE POLICY bench_run_read ON watch.bench_run FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.bench_run TO meesam_staff, meesam_admin, meesam_worker;

CREATE TABLE watch.bench_result (
  run_id  uuid NOT NULL REFERENCES watch.bench_run(id) ON DELETE CASCADE,
  pair_id uuid NOT NULL REFERENCES watch.bench_pair(id) ON DELETE CASCADE,
  band    text NOT NULL CHECK (band IN ('very_high', 'high', 'medium', 'low', 'none')),
  score   numeric NOT NULL,
  reasons jsonb NOT NULL DEFAULT '[]'::jsonb,
  PRIMARY KEY (run_id, pair_id)
);
ALTER TABLE watch.bench_result ENABLE ROW LEVEL SECURITY;
CREATE POLICY bench_result_read ON watch.bench_result FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.bench_result TO meesam_staff, meesam_admin, meesam_worker;

-- a pair added by the lead
CREATE FUNCTION watch.fn_bench_add(p_a jsonb, p_b jsonb, p_expected text, p_note text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE v uuid; a jsonb := jsonb_strip_nulls(jsonb_build_object('en', NULLIF(btrim(p_a ->> 'en'), ''), 'ar', NULLIF(btrim(p_a ->> 'ar'), '')));
        b jsonb := jsonb_strip_nulls(jsonb_build_object('en', NULLIF(btrim(p_b ->> 'en'), ''), 'ar', NULLIF(btrim(p_b ->> 'ar'), '')));
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF a = '{}'::jsonb OR b = '{}'::jsonb OR p_expected NOT IN ('alert', 'no_alert') THEN RAISE EXCEPTION 'two wordings and an answer are required' USING ERRCODE = '22023'; END IF;
  INSERT INTO watch.bench_pair (source, a_text, b_text, expected, note, added_by)
  VALUES ('lead', a, b, p_expected, NULLIF(btrim(left(p_note, 300)), ''), platform.current_user_id()) RETURNING id INTO v;
  RETURN v;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_add(jsonb, jsonb, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_add(jsonb, jsonb, text, text) TO meesam_staff, meesam_admin;

CREATE FUNCTION watch.fn_bench_remove(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  DELETE FROM watch.bench_pair WHERE id = p_id AND source = 'lead';
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_remove(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_remove(uuid) TO meesam_staff, meesam_admin;

-- the lead asks for a scoring, or for a public set to be loaded; the worker does the work
CREATE FUNCTION watch.fn_bench_run_request() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE v uuid;
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.bench_pair) THEN RAISE EXCEPTION 'the bench has no pairs' USING ERRCODE = '22004'; END IF;
  INSERT INTO watch.bench_run (requested_by) VALUES (platform.current_user_id()) RETURNING id INTO v;
  PERFORM platform.enqueue_job('watch.bench_run', jsonb_build_object('id', v), now(), 'watch.bench_run:' || v);
  RETURN v;
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'a scoring is already running' USING ERRCODE = '23505';
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_run_request() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_run_request() TO meesam_staff, meesam_admin;

CREATE FUNCTION watch.fn_bench_import_request(p_set text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_set <> 'cmad' THEN RAISE EXCEPTION 'unknown set' USING ERRCODE = '22023'; END IF;
  PERFORM platform.enqueue_job('watch.bench_import', jsonb_build_object('set', p_set), now(), 'watch.bench_import:' || p_set || ':' || to_char(now(), 'YYYYMMDDHH24MI'));
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_import_request(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_import_request(text) TO meesam_staff, meesam_admin;

-- the worker's side: rows of a public set (a JSON array of {ref, a, b, a_classes, b_classes, a_image_key, b_image_key, note})
CREATE FUNCTION watch.fn_bench_import_rows(p_source text, p_rows jsonb) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  IF p_source <> 'cmad' THEN RAISE EXCEPTION 'unknown set' USING ERRCODE = '22023'; END IF;
  INSERT INTO watch.bench_pair (source, ref, a_text, b_text, a_classes, b_classes, a_image_key, b_image_key, expected, note)
  SELECT p_source, left(r ->> 'ref', 120), r -> 'a', r -> 'b',
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'a_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         COALESCE(ARRAY(SELECT x::smallint FROM jsonb_array_elements_text(COALESCE(r -> 'b_classes', '[]')) x WHERE x ~ '^[0-9]{1,2}$'), '{}'),
         r ->> 'a_image_key', r ->> 'b_image_key', 'alert', left(r ->> 'note', 300)
    FROM jsonb_array_elements(p_rows) r
   WHERE r ->> 'ref' IS NOT NULL AND jsonb_typeof(r -> 'a') = 'object' AND jsonb_typeof(r -> 'b') = 'object' AND r -> 'a' <> '{}' AND r -> 'b' <> '{}'
  ON CONFLICT (source, ref) DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_import_rows(text, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_import_rows(text, jsonb) TO meesam_worker;

-- one scoring: every pair through the watch's own word engine with the settings and the global levels in force
CREATE FUNCTION watch.fn_bench_run_do(p_run uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE cfg watch.engine_config; th watch.threshold; s jsonb;
BEGIN
  UPDATE watch.bench_run SET status = 'running' WHERE id = p_run AND status = 'queued';
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  SELECT * INTO th FROM watch.threshold WHERE scope = 'global' ORDER BY version DESC LIMIT 1;
  INSERT INTO watch.bench_result (run_id, pair_id, band, score, reasons)
  SELECT p_run, p.id,
         CASE WHEN m.best >= th.band_very_high THEN 'very_high' WHEN m.best >= th.band_high THEN 'high' WHEN m.best >= th.band_medium THEN 'medium' WHEN m.best >= th.floor THEN 'low' ELSE 'none' END,
         round(m.best, 4), m.reasons
    FROM watch.bench_pair p CROSS JOIN LATERAL watch.fn_text_match(p.a_norm, p.b_norm, cfg.rules) m
   WHERE p.a_norm IS NOT NULL AND p.b_norm IS NOT NULL AND p.a_norm <> '{}' AND p.b_norm <> '{}';
  -- per source and expected answer: how many pairs reached each band; "alerted" is Medium or stronger (Founder ruling 22 Nov 2026)
  SELECT jsonb_object_agg(k, v) INTO s FROM (
    SELECT p.source || ':' || p.expected AS k,
           jsonb_build_object('pairs', count(*), 'alerted', count(*) FILTER (WHERE r.band IN ('very_high', 'high', 'medium')),
                              'very_high', count(*) FILTER (WHERE r.band = 'very_high'), 'high', count(*) FILTER (WHERE r.band = 'high'),
                              'medium', count(*) FILTER (WHERE r.band = 'medium'), 'low', count(*) FILTER (WHERE r.band = 'low'),
                              'none', count(*) FILTER (WHERE r.band = 'none')) AS v
      FROM watch.bench_result r JOIN watch.bench_pair p ON p.id = r.pair_id WHERE r.run_id = p_run GROUP BY p.source, p.expected) x;
  UPDATE watch.bench_run SET status = 'done', config = cfg.version, summary = COALESCE(s, '{}'), finished_at = now(),
         pairs = (SELECT count(*) FROM watch.bench_result WHERE run_id = p_run)
   WHERE id = p_run;
  -- only the last five scorings keep their results
  DELETE FROM watch.bench_result r USING watch.bench_run b WHERE b.id = r.run_id
     AND b.id NOT IN (SELECT id FROM watch.bench_run ORDER BY created_at DESC LIMIT 5);
  RETURN s;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_run_do(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_run_do(uuid) TO meesam_worker;

CREATE FUNCTION watch.fn_bench_run_fail(p_run uuid, p_error text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  UPDATE watch.bench_run SET status = 'failed', error = left(p_error, 500), finished_at = now() WHERE id = p_run AND status IN ('queued', 'running')
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_run_fail(uuid, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_run_fail(uuid, text) TO meesam_worker;

-- the outcome of a public set's load, kept for the page
CREATE TABLE watch.bench_import (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  source     text NOT NULL,
  status     text NOT NULL CHECK (status IN ('done', 'failed')),
  added      integer NOT NULL DEFAULT 0,
  rows_seen  integer NOT NULL DEFAULT 0,
  detail     text NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE watch.bench_import ENABLE ROW LEVEL SECURITY;
CREATE POLICY bench_import_read ON watch.bench_import FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
GRANT SELECT ON watch.bench_import TO meesam_staff, meesam_admin, meesam_worker;
CREATE FUNCTION watch.fn_bench_import_log(p_source text, p_status text, p_added integer, p_rows integer, p_detail text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  INSERT INTO watch.bench_import (source, status, added, rows_seen, detail) VALUES (p_source, p_status, GREATEST(0, p_added), GREATEST(0, p_rows), left(p_detail, 1000))
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_import_log(text, text, integer, integer, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_import_log(text, text, integer, integer, text) TO meesam_worker;

COMMIT;
