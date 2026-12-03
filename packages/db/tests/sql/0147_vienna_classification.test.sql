-- Tests for migration 0147: the Vienna Classification, 10th edition, as reference data.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT (SELECT count(*) FROM registry.vienna_code WHERE edition = 'VCL10') = 1955, 'all codes';
  ASSERT (SELECT count(*) FILTER (WHERE level = 'category') || '/' || count(*) FILTER (WHERE level = 'division') || '/' || count(*) FILTER (WHERE level = 'section') || '/' || count(*) FILTER (WHERE level = 'auxiliary')
            FROM registry.vienna_code WHERE edition = 'VCL10') = '29/145/845/936', 'by level';
  ASSERT (SELECT text ->> 'en' FROM registry.vienna_code WHERE edition = 'VCL10' AND code = '26.01.04') LIKE 'Two circles%', 'a section in English';
  ASSERT (SELECT text ? 'fr' FROM registry.vienna_code WHERE edition = 'VCL10' AND code = '01.01'), 'and in French';
  ASSERT (SELECT text ->> 'en' FROM registry.vienna_code WHERE edition = 'VCL10' AND code = '28.01') = 'INSCRIPTIONS IN ARABIC CHARACTERS', 'Arabic inscriptions';
  ASSERT NOT EXISTS (SELECT 1 FROM registry.vienna_code c WHERE c.parent IS NOT NULL AND NOT EXISTS (SELECT 1 FROM registry.vienna_code p WHERE p.edition = c.edition AND p.code = c.parent)), 'every parent exists';
  ASSERT registry.fn_vienna_code('26.1.4') = '26.01.04' AND registry.fn_vienna_code('260104') = '26.01.04' AND registry.fn_vienna_code(' 26 01 04 ') = '26.01.04'
     AND registry.fn_vienna_code('A 26.01.04') = '26.01.04' AND registry.fn_vienna_code('27.5') = '27.05' AND registry.fn_vienna_code('2701') = '27.01'
     AND registry.fn_vienna_code('x1') IS NULL AND registry.fn_vienna_code(NULL) IS NULL, 'codes as printed';
END $$;
SET LOCAL ROLE meesam_app;
DO $$ BEGIN ASSERT (SELECT count(*) FROM registry.vienna_code) > 0, 'readable by the app'; END $$;
RESET ROLE;
ROLLBACK;
\echo ALL 0147 TESTS PASSED
