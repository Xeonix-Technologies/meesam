-- 0249: the one-time filling of production from staging, its request and its record
-- (Founder rulings 22 Dec 2026 "go for C" and 23 Dec 2026; docs/production-filling-review.md).
-- A System Administrator, and nobody else, asks the worker for a rehearsal (everything is done and then undone, the
-- counts are kept here) or for the real run. The real run is allowed only after a rehearsal that ended well in the
-- last 24 hours, and only once: after a filling that ended well no other is started.
-- The login that asks is recorded on every carried row that names "who" ("my name", 23 Dec 2026).
-- The work itself is the worker's job platform.fill (apps/worker/src/fill.ts); this migration adds no data.
BEGIN;

CREATE TABLE platform.filling_run (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  mode          text NOT NULL CHECK (mode IN ('rehearsal', 'run')),
  registry_code text NOT NULL DEFAULT 'AE',     -- the pilot's registry (ruling of 19 Dec 2026: "UAE only")
  requested_by  uuid NOT NULL REFERENCES core.app_user(id),
  started_at    timestamptz NOT NULL DEFAULT now(),
  finished_at   timestamptz NULL,
  ok            boolean NULL,                   -- NULL while running
  error         text NULL,
  report        jsonb NULL                      -- {tables: [{table, read, added, already_here_or_left_out, changed, files}], files, notes}
);
CREATE INDEX ON platform.filling_run (started_at DESC);
ALTER TABLE platform.filling_run ENABLE ROW LEVEL SECURITY;
CREATE POLICY filling_run_read ON platform.filling_run FOR SELECT TO meesam_staff, meesam_admin, meesam_worker USING (true);
CREATE POLICY filling_run_write ON platform.filling_run FOR ALL TO meesam_worker USING (true) WITH CHECK (true);
GRANT SELECT ON platform.filling_run TO meesam_staff, meesam_admin;
GRANT SELECT, INSERT, UPDATE ON platform.filling_run TO meesam_worker;

CREATE FUNCTION platform.fn_fill_request(p_mode text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_id uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_mode NOT IN ('rehearsal', 'run') THEN RAISE EXCEPTION 'unknown mode' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM platform.filling_run f WHERE f.finished_at IS NULL AND f.started_at > now() - interval '6 hours') THEN
    RAISE EXCEPTION 'a filling is already running' USING ERRCODE = '55006';
  END IF;
  IF EXISTS (SELECT 1 FROM platform.filling_run f WHERE f.mode = 'run' AND f.ok) THEN
    RAISE EXCEPTION 'production was already filled' USING ERRCODE = 'unique_violation';
  END IF;
  IF p_mode = 'run' AND NOT EXISTS (SELECT 1 FROM platform.filling_run f WHERE f.mode = 'rehearsal' AND f.ok AND f.finished_at > now() - interval '24 hours') THEN
    RAISE EXCEPTION 'no rehearsal ended well in the last 24 hours' USING ERRCODE = 'P0002';
  END IF;
  INSERT INTO platform.filling_run (mode, requested_by) VALUES (p_mode, v_me) RETURNING id INTO v_id;
  PERFORM platform.enqueue_job('platform.fill', jsonb_build_object('run_id', v_id), now(), 'platform.fill:' || v_id::text);
  RETURN v_id;
END $$;
REVOKE EXECUTE ON FUNCTION platform.fn_fill_request(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_fill_request(text) TO meesam_staff, meesam_admin;

COMMIT;
