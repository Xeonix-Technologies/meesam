-- 0230: the UAE's bulletin is expected every working day (Founder ruling 19 Dec 2026). The Release calendar and the
-- "Collected by hand" panel said "Every 14 days" and expected 22 Dec, while MoET has published daily since its new
-- system of 7 Dec 2026. For a source of this rhythm the next expected release is the first working day after the latest
-- issue Meesam holds, by the working days of the registry's own profile (its weekend and holidays, as in 0217). It is a
-- hint for lateness, never a deadline, and changes nothing about how an issue is read.
BEGIN;

CREATE FUNCTION watch.fn_schedule_working_days() RETURNS trigger
LANGUAGE plpgsql SET search_path = watch, registry, public, pg_temp AS $$
DECLARE v_reg uuid; v_last date;
BEGIN
  SELECT s.registry_id INTO v_reg FROM watch.publication_source s WHERE s.id = NEW.source_id;
  SELECT max(i.published_on) INTO v_last FROM watch.publication_issue i WHERE i.source_id = NEW.source_id AND i.object_key IS NOT NULL;
  IF v_last IS NOT NULL THEN NEW.expected_next := registry.fn_add_working_days(v_reg, v_last, 1); END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER publication_schedule_working_days BEFORE INSERT OR UPDATE ON watch.publication_schedule
  FOR EACH ROW WHEN (NEW.frequency = 'working_days') EXECUTE FUNCTION watch.fn_schedule_working_days();

UPDATE watch.publication_schedule c SET frequency = 'working_days', updated_at = now()
  FROM watch.publication_source s JOIN registry.registry g ON g.id = s.registry_id
 WHERE c.source_id = s.id AND g.code = 'AE' AND s.stream = 'national_bulletin';
UPDATE watch.publication_source s SET cadence = 'every working day since 7 Dec 2026 (MoET''s new system); fortnightly before', updated_at = now()
  FROM registry.registry g WHERE g.id = s.registry_id AND g.code = 'AE' AND s.stream = 'national_bulletin';

COMMIT;
