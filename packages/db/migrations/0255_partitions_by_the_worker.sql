-- 0255 — The nightly housekeeping may make the partitions ahead
-- Seen in production's worker log, 26 Dec 2026: "permission denied for schema platform" at
-- platform.ensure_month_partitions('platform', 'audit_event', 12). The three functions that make the partitions
-- ahead (months of the audit and telemetry records, years of the watch's candidates, years of each registry's
-- published marks) ran with the rights of whoever called them, and the worker's role may not create tables. They
-- worked in the migrations, which run as the owner, and have failed in the worker each night since the first new
-- month was due (December 2026), so no partition has been added since the database was made. Nothing is missing
-- today (the migrations made them well ahead), but telemetry would have no month from March 2027 and the audit
-- record none from December 2027. The functions now run with their owner's rights; who may call them is unchanged
-- (the worker and staff roles, never the application's role: 0001), and they build names only from their own format.
BEGIN;

ALTER FUNCTION platform.ensure_month_partitions(text, text, integer) SECURITY DEFINER SET search_path = platform, watch, public, pg_temp;
ALTER FUNCTION platform.ensure_year_partitions(text, text, integer) SECURITY DEFINER SET search_path = platform, watch, public, pg_temp;
ALTER FUNCTION watch.ensure_published_mark_partitions(uuid, integer) SECURITY DEFINER SET search_path = watch, registry, platform, public, pg_temp;

-- what the worker could not do since December is done now
SELECT platform.ensure_month_partitions('platform', 'audit_event', 12);
SELECT platform.ensure_month_partitions('platform', 'telemetry_event', 3);
SELECT platform.ensure_year_partitions('watch', 'candidate', 1);
SELECT watch.ensure_published_mark_partitions(id, 1) FROM registry.registry;

COMMIT;
