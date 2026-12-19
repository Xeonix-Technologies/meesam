-- 0233: the holder is told when a reading is already in use (scenario 11, steps 5 to 7, 19 Dec 2026).
-- 493611 (issue 355): the applicant printed "واحات ل?ستثمار" was read "واحات للاستثمار" and borne out by a bulletin, so in
-- use; yet the holder's page said "Meesam proposes to read it as … used once you confirm it". The holder is still asked
-- (Founder rulings 7 and 8 Dec 2026: told of the misprint and of the reading, says whether it is right), but the page
-- must say the truth about the reading's state. This gives the page the lines of a trademark whose reading is in use.
BEGIN;

CREATE FUNCTION watch.fn_record_print_fixes_in_use(p_record_id uuid) RETURNS SETOF uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = watch, registry, core, platform, public, pg_temp AS $$
  SELECT x.fix_id FROM watch.fn_record_print_fixes(p_record_id) x JOIN watch.print_fix f ON f.id = x.fix_id WHERE f.state = 'accepted'
$$;
REVOKE EXECUTE ON FUNCTION watch.fn_record_print_fixes_in_use(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_record_print_fixes_in_use(uuid) TO meesam_app;

COMMIT;
