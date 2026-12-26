-- 0256 — The last day to oppose that an issue prints is the one Meesam shows
-- Founder ruling 25 Dec 2026, after MoET's answers by telephone: the UAE period is still 30 days and MoET will
-- return to it, but the issues of its new form print longer periods for now (35, 40, 50 days), and "we will stick
-- to the date in each print". So an issue whose form prints its own last day carries that day, and where Meesam has
-- not read that day from such an issue it shows none: it never puts its own 30-day reckoning there as if it were
-- the registry's (CLAUDE.md, rule 7).
--
-- The reader already keeps what the closing sentence of each accepted mark prints (0252: `oppose_until`, written
-- "DD-MM-YYYY", kept with the mark under extraction.other). Nothing new is stored. Two small functions say what an
-- issue printed, and watch.fn_opposition_deadline, which every alert, page and list already asks, answers from
-- them first:
--   * the issue's marks print a last day            -> that day (the earliest, should two ever differ);
--   * the issue's form prints one, none was read    -> no day;
--   * any other issue                               -> the registry profile's period, as before.
-- Which form prints its last day is the source's own setting (a `closing` pattern for `oppose_until`), not a name
-- written here. An alert keeps the day it was raised with (ruling of 20 Dec 2026): nothing already raised changes.
BEGIN;

-- both questions are asked for every line of a list of issues: each is answered from a small index, not by reading the marks
CREATE INDEX published_mark_printed_oppose ON watch.published_mark (registry_id, publication_date) WHERE (extraction #>> '{other,oppose_until}') IS NOT NULL;
CREATE INDEX published_mark_day_part ON watch.published_mark (registry_id, publication_date, (extraction ->> 'part'));

CREATE FUNCTION watch.fn_printed_oppose_until(p_registry_id uuid, p_published date) RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
  SELECT min(to_date(m.extraction #>> '{other,oppose_until}', 'DD-MM-YYYY'))
    FROM watch.published_mark m
   WHERE m.registry_id = p_registry_id AND m.publication_date = p_published
     AND (m.extraction #>> '{other,oppose_until}') IS NOT NULL
     AND m.extraction #>> '{other,oppose_until}' ~ '^(0[1-9]|[12][0-9]|3[01])-(0[1-9]|1[0-2])-20[0-9]{2}$'
$$;

-- does an issue of this registry and day come in a form that prints its own last day to oppose?
CREATE FUNCTION watch.fn_prints_oppose_until(p_registry_id uuid, p_published date) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
  WITH k AS (
    -- the forms of this registry's sources that print their own last day (settings; a handful at most)
    SELECT DISTINCT f ->> 'key' AS part
      FROM watch.publication_source s
      CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(s.fetch_spec #> '{read,forms}') = 'array' THEN s.fetch_spec #> '{read,forms}' ELSE '[]'::jsonb END) f
      CROSS JOIN LATERAL jsonb_array_elements(CASE WHEN jsonb_typeof(f #> '{pairs,closing}') = 'array' THEN f #> '{pairs,closing}' ELSE '[]'::jsonb END) c
     WHERE s.registry_id = p_registry_id AND c ->> 'field' = 'oppose_until')
  SELECT EXISTS (SELECT 1 FROM k JOIN watch.published_mark m
                     ON m.registry_id = p_registry_id AND m.publication_date = p_published AND (m.extraction ->> 'part') = k.part)
$$;

CREATE OR REPLACE FUNCTION watch.fn_opposition_deadline(p_registry_id uuid, p_published date) RETURNS date
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, public, pg_temp AS $$
  SELECT CASE
    WHEN watch.fn_printed_oppose_until(p_registry_id, p_published) IS NOT NULL THEN watch.fn_printed_oppose_until(p_registry_id, p_published)
    WHEN watch.fn_prints_oppose_until(p_registry_id, p_published) THEN NULL
    ELSE (SELECT CASE WHEN COALESCE((p.rules #>> '{timers,oppose,verified}')::boolean, false) THEN
                   CASE WHEN p.rules #>> '{timers,oppose,days}' IS NOT NULL THEN p_published + (p.rules #>> '{timers,oppose,days}')::integer
                        WHEN p.rules #>> '{timers,oppose,months}' IS NOT NULL THEN (p_published + make_interval(months => (p.rules #>> '{timers,oppose,months}')::integer))::date END END
            FROM registry.fn_current_profile(p_registry_id, p_published) p) END
$$;

GRANT EXECUTE ON FUNCTION watch.fn_printed_oppose_until(uuid, date), watch.fn_prints_oppose_until(uuid, date) TO meesam_worker, meesam_staff, meesam_admin, meesam_app;

COMMIT;
