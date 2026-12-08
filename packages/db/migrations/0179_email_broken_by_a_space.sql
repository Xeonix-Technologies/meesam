-- 0179: an e-mail the bulletin breaks with a space (Founder, 8 Dec 2026: "some emails are in the bulletin but not
-- filled"; UAE: "lama.qousi@e pg.ae", where the line of the address turned inside the address). The reader now
-- takes an e-mail whole first; failing that, it joins one space beside the "@" or inside the name that follows it,
-- up to the first dot. The address itself stays as printed (rule 13); the lead or a System Administrator can correct
-- the e-mail of a mark (0178) where the joining is wrong.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_text_email(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT lower(COALESCE(
    (regexp_match(COALESCE(p, ''), '([A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+)'))[1],
    (SELECT m[1] || '@' || m[2] || COALESCE(m[3], '') || m[4]
       FROM regexp_match(COALESCE(p, ''), '([A-Za-z0-9._%+-]+)[ \t\r\n]?@[ \t\r\n]?([A-Za-z0-9-]+)(?:[ \t\r\n]([A-Za-z0-9-]+))?((?:\.[A-Za-z0-9-]+)+)') m)))
$$;

-- the marks already held, read again with it
INSERT INTO watch.mark_email (mark_id, registry_id, printed)
SELECT m.id, m.registry_id, watch.fn_text_email(m.extraction ->> 'applicant_address')
  FROM watch.published_mark m
 WHERE strpos(COALESCE(m.extraction ->> 'applicant_address', ''), '@') > 0
   AND watch.fn_text_email(m.extraction ->> 'applicant_address') IS NOT NULL
   AND EXISTS (SELECT 1 FROM watch.reuse_register u WHERE u.registry_id = m.registry_id AND u.may_derive IS TRUE)
ON CONFLICT (mark_id) DO UPDATE SET printed = EXCLUDED.printed WHERE watch.mark_email.printed IS DISTINCT FROM EXCLUDED.printed;

COMMIT;
