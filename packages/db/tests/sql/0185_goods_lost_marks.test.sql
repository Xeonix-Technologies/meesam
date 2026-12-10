-- Tests for migration 0185: a "?" around a whole word is a lost mark; one comma where the separator itself is missing.
BEGIN;
SET client_min_messages = warning;
INSERT INTO watch.print_vocab (word, n) VALUES ('شوكولاتةزق', 5), ('خبززق', 7), ('كعكزق', 3), ('شطائرزق', 3), ('سندويشاتزق', 3), ('بيتزازق', 4), ('لحمزق', 2), ('انشازق', 2) ON CONFLICT (word) DO NOTHING;
DO $$ DECLARE r text; BEGIN
  r := watch.fn_print_goods_marks('?شوكولاتةزق?؛ ?خبززق? و?كعكزق?؛ ?شطائرزق (سندويشاتزق)?؛ [?سندويشاتزق?]؛ ?بيتزازق?؛ شطائرزق (?سندويشاتزق) لحمزق?؛ توابل');
  ASSERT r = 'شوكولاتةزق؛ خبززق، وكعكزق؛ شطائرزق (سندويشاتزق)؛ [سندويشاتزق]؛ بيتزازق؛ شطائرزق (سندويشاتزق) لحمزق؛ توابل', 'the marks around whole words are read as nothing, the missing separator as one comma: ' || r;
  r := watch.fn_print_goods_marks('بيتزازق? ?خبززق? ?سندويشاتزق?');
  ASSERT r = 'بيتزازق، خبززق، سندويشاتزق', 'one comma between two wrapped terms, none at the end: ' || r;
  ASSERT watch.fn_print_goods_marks('?مجهولزق? و خب?ززق') = '?مجهولزق? و خب?ززق', 'a word nobody printed, and a "?" inside a word, are left';
  ASSERT watch.fn_print_goods_marks('انشا? زق؛ ?يتامينات') = 'انشا? زق؛ ?يتامينات', 'a "?" after an alef, and a missing first letter, are left to the word reading';
  ASSERT watch.fn_print_goods_marks('خبززق، كعكزق') = 'خبززق، كعكزق', 'a text with no "?" is untouched';
END $$;
ROLLBACK;
\echo ALL 0185 TESTS PASSED
