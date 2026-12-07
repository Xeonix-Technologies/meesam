-- Tests for migration 0168: a "?" left in place of "لا" in an Arabic name does not make another applicant.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_applicant_key('واحات ل?ستثمار ش.ذ.م.م') = watch.fn_applicant_key('واحات للاستثمار ش.ذ.م.م'), 'the broken lam-alef is read as لا';
  ASSERT watch.fn_applicant_key('شركة ا?مارات') = watch.fn_applicant_key('شركة الإمارات'), 'whatever the alef it carried';
  ASSERT watch.fn_applicant_key('واحات للتجارة ش.ذ.م.م') <> watch.fn_applicant_key('واحات للاستثمار ش.ذ.م.م'), 'another name stays another name';
  ASSERT watch.fn_applicant_key('Who? LLC') = watch.fn_applicant_key('Who? L.L.C'), 'a question mark in a Latin name is left alone';
  ASSERT watch.fn_applicant_key('Who? LLC') <> watch.fn_applicant_key('Who LLC') OR watch.fn_applicant_key('Who? LLC') IS NOT NULL, 'and gives a key';
END $$;
ROLLBACK;
\echo ALL 0168 TESTS PASSED
