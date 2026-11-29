-- 0122 — Readings come before pictures and fingerprints in the worker's queue
-- Found 29 Nov 2026, on the Founder's loading of some thirty past issues: the readings he asked for stayed
-- "Waiting" for a long time. The worker takes one job at a time, oldest first, and every issue already read had
-- left behind the cutting of its marks' pictures and their fingerprints (two model calls per mark, some 1,400
-- marks an issue), all at the same priority as the readings. Nothing was lost; the order was wrong.
-- The order is now by kind: a reading first, then the comparison and everything else as before, then the
-- pictures, then the fingerprints and translations. A job queued with a priority of its own keeps it.
BEGIN;

CREATE FUNCTION platform.trg_job_priority() RETURNS trigger LANGUAGE plpgsql AS $$
BEGIN
  IF NEW.priority = 100 THEN
    NEW.priority := CASE NEW.kind WHEN 'watch.read_run' THEN 50 WHEN 'watch.mark_pictures' THEN 150 WHEN 'watch.mark_pages' THEN 150
                                  WHEN 'watch.mark_embed' THEN 200 WHEN 'watch.translate' THEN 200 ELSE 100 END;
  END IF;
  RETURN NEW;
END $$;
CREATE TRIGGER job_priority BEFORE INSERT ON platform.job FOR EACH ROW EXECUTE FUNCTION platform.trg_job_priority();

-- what is waiting now takes the same order
UPDATE platform.job SET priority = CASE kind WHEN 'watch.read_run' THEN 50 WHEN 'watch.mark_pictures' THEN 150 WHEN 'watch.mark_pages' THEN 150 ELSE 200 END
 WHERE status = 'queued' AND priority = 100 AND kind IN ('watch.read_run', 'watch.mark_pictures', 'watch.mark_pages', 'watch.mark_embed', 'watch.translate');

COMMIT;
