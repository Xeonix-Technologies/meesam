-- 0197: a registry that gives a mark one number for life (Founder's finding, 11 Dec 2026).
-- The UAE prints the application's number on the registration certificate: there is no second, "registration"
-- number to enter. The advisory check "Registration number: not provided for the stage reached" asked for one.
-- The fact is data on the registry's profile (rule 4: nothing about a registry is a literal in code):
--   rules.numbers.one_number = true  -> a registered mark that has its application number lacks nothing.
BEGIN;

UPDATE registry.registry_profile p
   SET rules = jsonb_set(p.rules, '{numbers}', COALESCE(p.rules -> 'numbers', '{}'::jsonb) || '{"one_number": true}'::jsonb, true)
  FROM registry.registry g
 WHERE g.id = p.registry_id AND g.code = 'AE';

-- the note already standing on such records is taken off (it is advisory, never a change of the record's data)
UPDATE core.record r
   SET warnings = COALESCE((SELECT jsonb_agg(w) FROM jsonb_array_elements(r.warnings) w
                             WHERE NOT (w ->> 'code' = 'missing_for_stage' AND w ->> 'field' = 'registration_no')), '[]'::jsonb)
  FROM registry.registry g
 WHERE g.id = r.registry_id AND g.code = 'AE' AND r.application_no IS NOT NULL
   AND jsonb_typeof(r.warnings) = 'array'
   AND r.warnings @> '[{"code": "missing_for_stage", "field": "registration_no"}]'::jsonb;

COMMIT;
