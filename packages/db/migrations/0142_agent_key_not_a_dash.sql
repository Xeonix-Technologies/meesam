-- 0142: a dash is not an agent's name (Founder, 2 Dec 2026: on Figures the "name" "-" stood as one agency with 87
-- marks; "these marks are not under one agency, '-' was mistaken as agency name"). Where a notice names no agent the
-- registry prints a dash. A printed "name" made only of punctuation, dashes and spaces now has no key: its marks are
-- counted with those that name no agent, and it can be neither merged, moved nor given contact details.
BEGIN;

CREATE OR REPLACE FUNCTION watch.fn_agent_key(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
  SELECT CASE WHEN regexp_replace(COALESCE(p, ''), '[[:space:][:punct:]' || U&'\2013\2014\2015\2212\0640\060C\061B\00B7\2022' || ']+', '', 'g') = '' THEN NULL
              ELSE NULLIF(lower(regexp_replace(btrim(p), '\s+', ' ', 'g')), '') END
$$;
-- the index of 0129 is built on this function: made anew, so that it holds the new answers (the table is in parts, and
-- an index over its parts cannot be rebuilt in place inside a transaction)
DROP INDEX watch.published_mark_agent_key;
CREATE INDEX published_mark_agent_key ON watch.published_mark (watch.fn_agent_key(agent_name)) WHERE agent_name IS NOT NULL;

-- whatever a person decided about such a "name" falls away with it
DELETE FROM watch.agent_name_kind     WHERE watch.fn_agent_key(agent_key) IS NULL;
DELETE FROM watch.agent_known         WHERE watch.fn_agent_key(agent_key) IS NULL;
DELETE FROM watch.agent_contact       WHERE watch.fn_agent_key(agent_key) IS NULL;
DELETE FROM watch.agent_name_decision WHERE watch.fn_agent_key(agent_key) IS NULL OR watch.fn_agent_key(counts_as) IS NULL;
UPDATE watch.agent_link SET removed_at = now() WHERE removed_at IS NULL AND watch.fn_agent_key(agent_key) IS NULL;

COMMIT;
