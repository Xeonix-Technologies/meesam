-- Tests for migration 0244: two words printed with no space between them are read as the two words.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO watch.print_vocab (word, n) VALUES ('خدماتزق', 6), ('التصميمزق', 3), ('نادرزقة', 1), ('كلمةزقواحدة', 4), ('كلمةزق', 5), ('واحدة', 5), ('ابجدزق', 4), ('هوززق', 4), ('ابجدزقهو', 4), ('ززق', 4)
  ON CONFLICT (word) DO UPDATE SET n = EXCLUDED.n;
DO $$ BEGIN
  ASSERT watch.fn_print_run_together('?خدماتزقالتصميمزق') = 'خدماتزق التصميمزق', 'a mark in front, two printed words behind it';
  ASSERT watch.fn_print_run_together('خدماتزقالتصميمزق?') = 'خدماتزق التصميمزق', 'the mark at the end';
  ASSERT watch.fn_print_run_together('خدماتزقالتصميمزق') IS NULL, 'a text with no "?" is not a misprint';
  ASSERT watch.fn_print_run_together('خدماتزق?التصميمزق') IS NULL, 'a "?" in the middle is not this reading';
  ASSERT watch.fn_print_run_together('?خدماتزقنادرزقة') IS NULL, 'not when one side is printed only once';
  ASSERT watch.fn_print_run_together('?خدماتزقمجهولزق') IS NULL, 'not when one side is no printed word';
  ASSERT watch.fn_print_run_together('?كلمةزقواحدة') IS NULL, 'not when the whole is a word the registry prints';
  ASSERT watch.fn_print_run_together('?ابجدزقهوززق') IS NULL, 'not when two cuts both give printed words';
END $$;
ROLLBACK;
\echo ALL 0244 TESTS PASSED
