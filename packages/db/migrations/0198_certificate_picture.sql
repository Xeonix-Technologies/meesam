-- 0198: the mark's picture inside its certificate (Founder ruling 11 Dec 2026: "the image can be taken from 3 sources,
-- Meesam uses the best one: image added, bulletin, certificate").
-- Which picture of a certificate file is the mark is data on the registry's profile, never a literal in code:
--   rules.certificate.picture = { page, skip: [[width, height], ...], min: [width, height] }
-- "skip" lists the sizes of the office's own pictures in the file. For the UAE ministry's certificate (seen on four
-- certificates of 2026): the header band, the seal, the code square and the signature. The one picture left on the
-- page is the mark; where more or fewer than one is left, nothing is taken.
BEGIN;

UPDATE registry.registry_profile p
   SET rules = jsonb_set(p.rules, '{certificate}', COALESCE(p.rules -> 'certificate', '{}'::jsonb) ||
               '{"picture": {"page": 1, "skip": [[7412, 1418], [316, 333], [305, 305], [567, 201]], "min": [100, 50]}}'::jsonb, true)
  FROM registry.registry g
 WHERE g.id = p.registry_id AND g.code = 'AE';

COMMIT;
