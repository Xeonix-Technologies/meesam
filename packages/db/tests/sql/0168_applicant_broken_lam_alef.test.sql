-- Tests for migration 0168, as changed by 0169: the rough rule ("?" read as "لا") gave way to Meesam's reading kept
-- beside the print; what stays of 0168 is that a "?" in a Latin name is left alone and other names stay other names.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_applicant_key('واحات للتجارة ش.ذ.م.م') <> watch.fn_applicant_key('واحات للاستثمار ش.ذ.م.م'), 'another name stays another name';
  ASSERT watch.fn_applicant_key('Who? LLC') = watch.fn_applicant_key('Who? L.L.C'), 'a question mark in a Latin name is left alone';
  ASSERT watch.fn_applicant_key('شركة ا?دارة') = watch.fn_applicant_key('شركة إدارة'), 'the hamza of an alef (0169)';
END $$;
ROLLBACK;
\echo ALL 0168 TESTS PASSED
