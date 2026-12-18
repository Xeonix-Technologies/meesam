-- 0224: every page is timed, and Meesam's System Administrators are told when one is slow (Founder, 16 Dec 2026:
-- "a way of measuring the time for each page and if it takes longer than expected Meesam sends email"; agreed the same
-- day: 3 seconds for every page, the e-mail to all System Administrators, at most one e-mail for a page in an hour).
-- What is kept of a slow page: its address with every number and identifier taken out, the time it took, and whether
-- it was opened or reached from another page. No account, no login, no trademark.
BEGIN;

CREATE TABLE platform.page_timing_rule (
  one boolean PRIMARY KEY DEFAULT true CHECK (one),
  expected_ms integer NOT NULL DEFAULT 3000 CHECK (expected_ms BETWEEN 500 AND 60000),
  mail_gap_minutes integer NOT NULL DEFAULT 60 CHECK (mail_gap_minutes BETWEEN 5 AND 1440),
  keep_days integer NOT NULL DEFAULT 30 CHECK (keep_days BETWEEN 1 AND 365)
);
INSERT INTO platform.page_timing_rule DEFAULT VALUES;
COMMENT ON TABLE platform.page_timing_rule IS 'how long a page may take before it counts as slow, and how often its e-mail may be sent (0224); configuration, one row';

CREATE TABLE platform.page_slow (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  at timestamptz NOT NULL DEFAULT now(),
  path text NOT NULL CHECK (length(path) BETWEEN 1 AND 120),
  ms integer NOT NULL CHECK (ms BETWEEN 0 AND 600000),
  nav text NOT NULL CHECK (nav IN ('open', 'move')),
  told_at timestamptz
);
CREATE INDEX page_slow_path_at ON platform.page_slow (path, at DESC);
CREATE INDEX page_slow_untold ON platform.page_slow (path) WHERE told_at IS NULL;
ALTER TABLE platform.page_timing_rule ENABLE ROW LEVEL SECURITY;
ALTER TABLE platform.page_slow ENABLE ROW LEVEL SECURITY;      -- no policy: reached only through the functions below
COMMENT ON TABLE platform.page_slow IS 'a page that took longer than expected: its address without identifiers, the time, how it was reached (0224)';

-- The time a page may take, for the page to measure itself against.
CREATE FUNCTION platform.fn_page_expected_ms() RETURNS integer
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, public, pg_temp AS $$
  SELECT expected_ms FROM platform.page_timing_rule
$$;

-- A page reports that it was slow. Kept only when it was slower than expected and its address carries no identifier.
CREATE FUNCTION platform.fn_page_slow_add(p_path text, p_ms integer, p_nav text) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, public, pg_temp AS $$
DECLARE v_rule platform.page_timing_rule;
BEGIN
  SELECT * INTO v_rule FROM platform.page_timing_rule;
  IF p_ms IS NULL OR p_ms < v_rule.expected_ms OR p_ms > 600000 THEN RETURN false; END IF;
  IF p_nav IS NULL OR p_nav NOT IN ('open', 'move') THEN RETURN false; END IF;
  -- letters, ":id", "/", "-", "_" and nothing else: a number or an identifier never reaches the table
  IF p_path IS NULL OR length(p_path) > 120 OR p_path !~ '^(/([a-z_-]+|:id))+$|^/$' THEN RETURN false; END IF;
  INSERT INTO platform.page_slow (path, ms, nav) VALUES (p_path, p_ms, p_nav);
  RETURN true;
END $$;

-- The worker's turn: the pages that were slow and have not been told of within the gap, each with its figures, for each
-- System Administrator. What it hands out is marked as told; rows past their keeping time are removed.
CREATE FUNCTION platform.fn_page_slow_notices_take()
RETURNS TABLE (email text, name text, locale text, path text, times integer, worst_ms integer, last_at timestamptz, expected_ms integer)
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE v_rule platform.page_timing_rule;
BEGIN
  SELECT * INTO v_rule FROM platform.page_timing_rule;
  DELETE FROM platform.page_slow p WHERE p.at < now() - make_interval(days => v_rule.keep_days);
  RETURN QUERY
  WITH due AS (
    SELECT p.path FROM platform.page_slow p WHERE p.told_at IS NULL
     GROUP BY p.path
    HAVING NOT EXISTS (SELECT 1 FROM platform.page_slow q WHERE q.path = p.path AND q.told_at > now() - make_interval(mins => v_rule.mail_gap_minutes))
  ), took AS (
    UPDATE platform.page_slow p SET told_at = now() FROM due d WHERE p.path = d.path AND p.told_at IS NULL
    RETURNING p.path, p.ms, p.at
  ), sums AS (
    SELECT t.path, count(*)::int AS times, max(t.ms)::int AS worst_ms, max(t.at) AS last_at FROM took t GROUP BY t.path
  )
  SELECT u.email::text, u.name, u.locale, s.path, s.times, s.worst_ms, s.last_at, v_rule.expected_ms
    FROM sums s
    CROSS JOIN core.app_user u JOIN core.account a ON a.id = u.account_id AND a.is_staff
   WHERE u.status = 'active' AND EXISTS (SELECT 1 FROM platform.staff_role r WHERE r.user_id = u.id AND r.role = 'system_admin')
   ORDER BY u.email, s.worst_ms DESC;
END $$;

-- System Admin, Slow pages: each page that was slow in the last days, with how often, the worst and the usual time.
CREATE FUNCTION platform.fn_page_slow_list(p_days integer)
RETURNS TABLE (path text, times integer, worst_ms integer, usual_ms integer, opened integer, last_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = platform, public, pg_temp AS $$
  SELECT p.path, count(*)::int, max(p.ms)::int, (percentile_cont(0.5) WITHIN GROUP (ORDER BY p.ms))::int,
         (count(*) FILTER (WHERE p.nav = 'open'))::int, max(p.at)
    FROM platform.page_slow p
   WHERE p.at > now() - make_interval(days => LEAST(GREATEST(COALESCE(p_days, 7), 1), 365))
   GROUP BY p.path ORDER BY max(p.at) DESC
$$;

REVOKE EXECUTE ON FUNCTION platform.fn_page_expected_ms(), platform.fn_page_slow_add(text, integer, text), platform.fn_page_slow_notices_take(), platform.fn_page_slow_list(integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_page_expected_ms(), platform.fn_page_slow_add(text, integer, text) TO meesam_app, meesam_staff;
GRANT EXECUTE ON FUNCTION platform.fn_page_slow_notices_take() TO meesam_worker, meesam_admin;
GRANT EXECUTE ON FUNCTION platform.fn_page_slow_list(integer), platform.fn_page_expected_ms() TO meesam_staff, meesam_admin;

COMMIT;
