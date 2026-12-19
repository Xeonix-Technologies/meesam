-- Tests for migration 0232: several "?" together at the edge of a whole word are lost marks, like one.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
INSERT INTO watch.print_vocab (word, n) VALUES ('بسكويتزق', 5), ('سمسمزق', 3), ('خبززق', 7), ('درامازق', 2) ON CONFLICT (word) DO NOTHING;
DO $$ DECLARE r text; BEGIN
  r := watch.fn_print_goods_marks('ويفرزق؛ ??بسكويتزق سمسمزق؛ سنابس');
  ASSERT r = 'ويفرزق؛ بسكويتزق سمسمزق؛ سنابس', 'two "?" before a whole word stand for nothing: ' || r;
  r := watch.fn_print_goods_marks('بسكويتزق??؛ و??خبززق؛ ???سمسمزق');
  ASSERT r = 'بسكويتزق؛ وخبززق؛ سمسمزق', 'after the word, after its "و", and three together: ' || r;
  r := watch.fn_print_goods_marks('بسكويتزق?? ??خبززق');
  ASSERT r = 'بسكويتزق، خبززق', 'one comma where the separator itself is missing: ' || r;
  ASSERT watch.fn_print_goods_marks('??مجهولزق؛ تابيزق???') = '??مجهولزق؛ تابيزق???', 'a word nobody printed keeps its print';
  ASSERT watch.fn_print_goods_marks('درامازقا??؛ بسك??ويتزق') = 'درامازقا??؛ بسك??ويتزق', 'after an alef, and inside a word, are left';
  r := watch.fn_print_goods_marks('?بسكويتزق?؛ ?خبززق? ?سمسمزق?');
  ASSERT r = 'بسكويتزق؛ خبززق، سمسمزق', 'one "?" is read as before (0185): ' || r;
END $$;
ROLLBACK;
\echo ALL 0232 TESTS PASSED
