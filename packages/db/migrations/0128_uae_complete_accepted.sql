-- 0128 — UAE: a mark of a current issue that is read complete is accepted without a person
-- Founder ruling 30 Nov 2026. He looked up his own application (488234, issue 353 of 3 Nov 2026) and Meesam did not
-- find it: the issue is a current one, so by rule 7 every mark in it was waiting for a person, and "I have to verify
-- all one by one". Past issues are accepted on their own since 0118, Türkiye since 0082. His choice for the UAE:
-- "Accept complete ones". A mark read from the bulletin's own text by rules, complete (its number, its classes, full
-- confidence), is accepted without a person; an incomplete one, and anything read by the AI reader, still waits in the
-- reviewer's queue. It is the source's setting (fetch_spec.read.accept = "complete"), so it stays a setting per
-- registry and can be withdrawn the same way. No schema change.
BEGIN;

UPDATE watch.publication_source s SET fetch_spec = jsonb_set(s.fetch_spec, '{read,accept}', '"complete"')
  FROM registry.registry g
 WHERE g.id = s.registry_id AND g.code = 'AE' AND s.fetch_spec ? 'read' AND jsonb_typeof(s.fetch_spec -> 'read') = 'object';

-- and for the readings already made of current issues (a past issue was accepted when it was read)
SELECT watch.fn_read_run_accept(u.id)
  FROM watch.read_run u
  JOIN watch.publication_issue i ON i.id = u.issue_id
  JOIN watch.publication_source s ON s.id = i.source_id
  JOIN registry.registry g ON g.id = s.registry_id
 WHERE g.code = 'AE' AND u.model = 'rules' AND u.status = 'done' AND NOT i.past
 ORDER BY u.created_at;

COMMIT;
