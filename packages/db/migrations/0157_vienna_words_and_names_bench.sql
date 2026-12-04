-- 0157 (Founder, 4 Dec 2026):
-- * Ruling: Vienna categories 27 and 28 mean "picture with words". Where a bulletin prints a mark's Vienna codes
--   ((531), kept as extraction.figure_codes), a picture classed in those categories holds words, so the reading of
--   words inside pictures ("only marks printed without wording") now also takes those pictures. The categories are
--   configuration (engine_config.rules.vienna.words), a new version.
-- * Trial: the Arabic–Latin test of arabnamer beside the watch's own matching ("measure and let me know"). The UAE
--   bulletin prints many marks in both scripts: a mark's Latin wording against its own Arabic wording should match;
--   against another mark's Arabic wording it should not. Staff only, never an alert.
BEGIN;

INSERT INTO watch.engine_config (version, engine, rules)
  SELECT max(version) + 1, (array_agg(engine ORDER BY version DESC))[1],
         (array_agg(rules ORDER BY version DESC))[1] || '{"vienna": {"words": ["27", "28"]}}'::jsonb
    FROM watch.engine_config;

-- the Vienna categories of a printed list of codes ("27.05.01; 28.01.00", "270501 280100", "27.5.1")
CREATE FUNCTION watch.fn_vienna_categories(p text) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
  SELECT COALESCE(array_agg(DISTINCT lpad(m[1], 2, '0')), '{}')
    FROM regexp_matches(COALESCE(p, ''), '(?:^|[^0-9])([0-9]{1,2})(?:\.[0-9]{1,2}\.[0-9]{1,2}|[0-9]{4})(?=$|[^0-9])', 'g') AS m
$$;

-- a picture the registry classed as words (the categories in force)
CREATE FUNCTION watch.fn_picture_has_words(p_extraction jsonb) RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  SELECT watch.fn_vienna_categories(p_extraction ->> 'figure_codes')
         && ARRAY(SELECT jsonb_array_elements_text(COALESCE((SELECT c.rules #> '{vienna,words}' FROM watch.engine_config c WHERE c.effective_from <= current_date ORDER BY c.version DESC LIMIT 1), '[]')))
$$;

CREATE OR REPLACE FUNCTION watch.fn_logo_pictures(p_issue_id uuid, p_only_unworded boolean) RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  SELECT count(*)::int FROM watch.published_mark m
   WHERE m.issue_id = p_issue_id AND m.extraction ? 'image_key' AND m.verify_state <> 'ai_extracted'
     AND (NOT p_only_unworded OR m.mark_text_norm IS NULL OR m.mark_text_norm = '{}'::jsonb OR watch.fn_picture_has_words(m.extraction))
$$;

CREATE OR REPLACE FUNCTION watch.fn_logo_run_next(p_run_id uuid, p_limit integer)
RETURNS TABLE (mark_id uuid, image_key text)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE r watch.logo_run;
BEGIN
  SELECT * INTO r FROM watch.logo_run WHERE id = p_run_id;
  IF r.id IS NULL OR r.status NOT IN ('queued', 'reading') THEN RETURN; END IF;
  IF r.status = 'queued' THEN UPDATE watch.logo_run SET status = 'reading', started_at = now(), updated_at = now() WHERE id = p_run_id; END IF;
  RETURN QUERY
    SELECT m.id, m.extraction ->> 'image_key' FROM watch.published_mark m
     WHERE m.issue_id = r.issue_id AND m.extraction ? 'image_key' AND m.verify_state <> 'ai_extracted' AND NOT (m.extraction ? 'logo_read')
       AND (NOT r.only_unworded OR m.mark_text_norm IS NULL OR m.mark_text_norm = '{}'::jsonb OR watch.fn_picture_has_words(m.extraction))
     ORDER BY (m.extraction ->> 'page') NULLS LAST, m.id LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 8), 20));
END $$;

-- ── The Arabic–Latin test ──
CREATE TABLE watch.bench_names_run (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  status       text NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'running', 'done', 'failed')),
  requested_by uuid NULL REFERENCES core.app_user (id),
  engine       text NULL,
  pairs        integer NOT NULL DEFAULT 0,
  summary      jsonb NULL,
  error        text NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  finished_at  timestamptz NULL
);
CREATE UNIQUE INDEX bench_names_run_one_active ON watch.bench_names_run ((true)) WHERE status IN ('queued', 'running');
CREATE TABLE watch.bench_names_result (
  run_id    uuid NOT NULL REFERENCES watch.bench_names_run (id) ON DELETE CASCADE,
  seq       integer NOT NULL,
  latin     text NOT NULL,
  arabic    text NOT NULL,
  expected  text NOT NULL CHECK (expected IN ('alert', 'no_alert')),
  ours      numeric NOT NULL,            -- the watch's own likeness of the two wordings, 0–1
  theirs    numeric NULL,                -- arabnamer's reference score, 0–100
  guess     text NULL,
  PRIMARY KEY (run_id, seq)
);
ALTER TABLE watch.bench_names_run ENABLE ROW LEVEL SECURITY;
ALTER TABLE watch.bench_names_result ENABLE ROW LEVEL SECURITY;
CREATE POLICY bench_names_run_read ON watch.bench_names_run FOR SELECT TO meesam_staff, meesam_admin USING (true);
CREATE POLICY bench_names_result_read ON watch.bench_names_result FOR SELECT TO meesam_staff, meesam_admin USING (true);
GRANT SELECT ON watch.bench_names_run, watch.bench_names_result TO meesam_staff, meesam_admin;

CREATE FUNCTION watch.fn_bench_names_request() RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, platform, public, pg_temp AS $$
DECLARE v uuid;
BEGIN
  IF NOT watch.fn_is_watch_lead() THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  INSERT INTO watch.bench_names_run (requested_by) VALUES (platform.current_user_id()) RETURNING id INTO v;
  PERFORM platform.enqueue_job('watch.bench_names', jsonb_build_object('run', v), now(), 'watch.bench_names:' || v, 200::smallint);
  RETURN v;
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'a test is already running' USING ERRCODE = '55006';
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_names_request() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_names_request() TO meesam_staff;

-- the pairs: up to p_limit marks of the registry printed in both scripts (accepted ones), each against its own Arabic
-- wording (should match) and against the Arabic wording of the next mark in a shuffled order (should not), with the
-- watch's own likeness of the two wordings under the settings in force
CREATE FUNCTION watch.fn_bench_names_pairs(p_run uuid, p_registry text, p_limit integer) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
DECLARE cfg jsonb; n integer;
BEGIN
  UPDATE watch.bench_names_run SET status = 'running' WHERE id = p_run AND status = 'queued';
  IF NOT FOUND THEN RETURN 0; END IF;
  SELECT rules INTO cfg FROM watch.engine_config WHERE effective_from <= current_date ORDER BY version DESC LIMIT 1;
  WITH m AS (
    SELECT DISTINCT ON (pm.mark_text_norm ->> 'en', pm.mark_text_norm ->> 'ar')
           btrim(pm.mark_text ->> 'en') AS latin, btrim(pm.mark_text ->> 'ar') AS arabic,
           pm.mark_text_norm ->> 'en' AS en_n, pm.mark_text_norm ->> 'ar' AS ar_n
      FROM watch.published_mark pm JOIN registry.registry g ON g.id = pm.registry_id
     WHERE g.code = p_registry AND pm.verify_state <> 'ai_extracted'
       AND COALESCE(btrim(pm.mark_text ->> 'en'), '') <> '' AND COALESCE(btrim(pm.mark_text ->> 'ar'), '') <> ''
       AND COALESCE(pm.mark_text_norm ->> 'en', '') <> '' AND COALESCE(pm.mark_text_norm ->> 'ar', '') <> ''
       AND char_length(pm.mark_text ->> 'en') <= 200 AND char_length(pm.mark_text ->> 'ar') <= 200
     ORDER BY pm.mark_text_norm ->> 'en', pm.mark_text_norm ->> 'ar', pm.id
  ), s AS (
    SELECT *, row_number() OVER (ORDER BY md5(latin || arabic)) AS k FROM m
  ), t AS (SELECT * FROM s WHERE k <= GREATEST(1, LEAST(COALESCE(p_limit, 1500), 5000))),
  c AS (SELECT count(*) AS c FROM t),
  pairs AS (
    SELECT t.k * 2 - 1 AS seq, t.latin, t.arabic, 'alert' AS expected, t.en_n, t.ar_n FROM t
    UNION ALL
    SELECT t.k * 2, t.latin, o.arabic, 'no_alert', t.en_n, o.ar_n FROM t, c JOIN t o ON true
     WHERE o.k = (t.k % c.c) + 1 AND c.c > 1
  )
  INSERT INTO watch.bench_names_result (run_id, seq, latin, arabic, expected, ours)
  SELECT p_run, p.seq, p.latin, p.arabic, p.expected,
         round(COALESCE((watch.fn_text_match(jsonb_build_object('en', p.en_n), jsonb_build_object('ar', p.ar_n), cfg)).best, 0), 4)
    FROM pairs p;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE watch.bench_names_run SET pairs = n WHERE id = p_run;
  RETURN n;
END $$;

CREATE FUNCTION watch.fn_bench_names_set(p_run uuid, p_scores jsonb) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
  UPDATE watch.bench_names_result r SET theirs = (x ->> 'score')::numeric, guess = left(x ->> 'guess', 200)
    FROM jsonb_array_elements(p_scores) x
   WHERE r.run_id = p_run AND r.seq = (x ->> 'seq')::int AND x ->> 'score' IS NOT NULL
$$;

-- the result: caught (should match, reached) and wrong (should not, reached), for the watch (Medium, 60%, or more),
-- arabnamer (its own default of 85) and either of the two
CREATE FUNCTION watch.fn_bench_names_end(p_run uuid, p_engine text, p_error text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = watch, public, pg_temp AS $$
DECLARE th numeric; s jsonb;
BEGIN
  SELECT band_medium INTO th FROM watch.threshold WHERE scope = 'global' ORDER BY version DESC LIMIT 1;
  SELECT jsonb_build_object(
    'should', count(*) FILTER (WHERE expected = 'alert'), 'should_not', count(*) FILTER (WHERE expected = 'no_alert'),
    'ours_caught', count(*) FILTER (WHERE expected = 'alert' AND ours >= th),
    'theirs_caught', count(*) FILTER (WHERE expected = 'alert' AND theirs >= 85),
    'either_caught', count(*) FILTER (WHERE expected = 'alert' AND (ours >= th OR theirs >= 85)),
    'ours_wrong', count(*) FILTER (WHERE expected = 'no_alert' AND ours >= th),
    'theirs_wrong', count(*) FILTER (WHERE expected = 'no_alert' AND theirs >= 85),
    'either_wrong', count(*) FILTER (WHERE expected = 'no_alert' AND (ours >= th OR theirs >= 85)),
    'theirs_unscored', count(*) FILTER (WHERE theirs IS NULL),
    'threshold', th) INTO s
    FROM watch.bench_names_result WHERE run_id = p_run;
  UPDATE watch.bench_names_run SET status = CASE WHEN p_error IS NULL THEN 'done' ELSE 'failed' END, engine = p_engine,
         summary = s, error = left(p_error, 500), finished_at = now() WHERE id = p_run;
END $$;
REVOKE EXECUTE ON FUNCTION watch.fn_bench_names_pairs(uuid, text, integer), watch.fn_bench_names_set(uuid, jsonb), watch.fn_bench_names_end(uuid, text, text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_bench_names_pairs(uuid, text, integer), watch.fn_bench_names_set(uuid, jsonb), watch.fn_bench_names_end(uuid, text, text) TO meesam_worker;

COMMIT;
