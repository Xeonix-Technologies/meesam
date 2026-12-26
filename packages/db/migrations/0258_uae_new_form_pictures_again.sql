-- 0258 — the new form's marks are cut once more
-- The first re-cut of 0257 was done by a worker that took each picture out of its page alone, where an image's number
-- counts from the first page of the stretch it was listed in, so most marks found no file (seen on staging 26 Dec
-- 2026: issue 358 showed 18 pictures for 27 marks). The worker now takes the pictures out of the same stretch as
-- the listing. This step only starts the marks again, exactly as 0257 did; nothing else changes.
BEGIN;
SELECT watch.fn_pictures_again_0257();
COMMIT;
