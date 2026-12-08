-- Tests for migration 0179: an e-mail broken by one space is read; a whole one is read as before.
BEGIN;
SET client_min_messages = warning;
DO $$ BEGIN
  ASSERT watch.fn_text_email(U&'P.J.S.C, \0627\064A\0645\064A\0644: lama.zqzq@e pg.ae, , , DUBAI') = 'lama.zqzq@epg.ae', 'a space inside the name after the @: ' || COALESCE(watch.fn_text_email('x: lama.zqzq@e pg.ae, , , DUBAI'), 'null');
  ASSERT watch.fn_text_email('Email: info @zqzq.ae') = 'info@zqzq.ae' AND watch.fn_text_email('Email: info@ zqzq.ae') = 'info@zqzq.ae', 'a space beside the @';
  ASSERT watch.fn_text_email('Bur Dubai, Email: Info@Example-Co.ae , UAE') = 'info@example-co.ae', 'a whole one, as before';
  ASSERT watch.fn_text_email('a@b.com Dubai office.one') = 'a@b.com', 'a whole one is not joined with the words after it';
  ASSERT watch.fn_text_email('no mail here') IS NULL AND watch.fn_text_email('@ nothing') IS NULL AND watch.fn_text_email(NULL) IS NULL, 'none';
END $$;
ROLLBACK;
\echo ALL 0179 TESTS PASSED
