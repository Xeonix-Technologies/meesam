-- 0225: the console's Verify marks list took 26 seconds (the first slow page the page timing of 0224 reported,
-- 18 Dec 2026). The list counted, for every issue, marks by what their extraction says, which opens the whole
-- extraction of every published mark on each visit. Three indexes let those counts be made without opening it.
BEGIN;

CREATE INDEX IF NOT EXISTS published_mark_issue_state ON watch.published_mark (issue_id, verify_state);
CREATE INDEX IF NOT EXISTS published_mark_issue_by_rules ON watch.published_mark (issue_id)
  WHERE verify_state = 'waived' AND (extraction ->> 'accepted') = 'rules';
CREATE INDEX IF NOT EXISTS published_mark_issue_corrected ON watch.published_mark (issue_id)
  WHERE verify_state = 'human_verified' AND jsonb_array_length(COALESCE(extraction -> 'corrected', '[]'::jsonb)) > 0;
ANALYZE watch.published_mark;

COMMIT;
