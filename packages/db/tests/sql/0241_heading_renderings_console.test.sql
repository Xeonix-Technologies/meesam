-- Tests for migration 0241: a person approves a registry's wording as one part of an edition's class heading.
\set ON_ERROR_STOP on
BEGIN;
SET client_min_messages = warning;
SELECT set_config('t241.admin', platform.fn_staff_invite('admin@x241.test', 'Admin TwoFortyOne', 'system_admin')::text, false);
SELECT set_config('t241.rev', platform.fn_staff_invite('rev@x241.test', 'Reviewer TwoFortyOne', 'publication_reviewer')::text, false);
UPDATE core.app_user SET status = 'active' WHERE email IN ('admin@x241.test', 'rev@x241.test');
SET LOCAL ROLE meesam_staff;
SELECT set_config('meesam.user_id', current_setting('t241.rev'), true);
DO $$ DECLARE code text := ''; BEGIN
  BEGIN PERFORM watch.fn_heading_rendering_set('AE', 35, 'NCL 11-2018', 1, 'صياغة تجربة', 'test'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '42501', 'a reviewer approves nothing: ' || code;
END $$;
SELECT set_config('meesam.user_id', current_setting('t241.admin'), true);
DO $$ DECLARE code text := ''; v uuid; n int; BEGIN
  ASSERT (SELECT count(*) FROM watch.fn_heading_parts('NCL 11-2018', 35)) = 4, 'class 35 of the 2018 edition has four parts: ' || (SELECT count(*) FROM watch.fn_heading_parts('NCL 11-2018', 35));
  ASSERT (SELECT part ->> 'en' FROM watch.fn_heading_parts('NCL 11-2018', 35) WHERE part_no = 1) ILIKE 'advertising', 'the first part is as WIPO issued it';
  ASSERT (SELECT 35 = ANY (classes) FROM watch.fn_heading_editions() WHERE edition = 'NCL 11-2018'), 'the edition lists its classes';
  SELECT count(*) INTO n FROM watch.fn_heading_renderings('ae') WHERE class_number = 35;
  ASSERT n = 4, 'the Founder''s own pairing of class 35 is listed: ' || n;
  BEGIN PERFORM watch.fn_heading_rendering_set('AE', 35, 'NCL 11-2018', 9, 'صياغة تجربة', 'test'); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = 'P0002', 'a part the heading does not have is refused: ' || code;
  code := '';
  BEGIN PERFORM watch.fn_heading_rendering_set('AE', 35, 'NCL 11-2018', 1, 'صياغة تجربة', '  '); EXCEPTION WHEN OTHERS THEN code := SQLSTATE; END;
  ASSERT code = '22023', 'a pairing without its ground is refused: ' || code;
  v := watch.fn_heading_rendering_set('ae', 35, 'NCL 11-2018', 1, '  صياغة   تجربة ', 'test: read on a certificate');
  ASSERT (SELECT wording = 'صياغة تجربة' AND part_no = 1 AND approved_by = 'Admin TwoFortyOne' AND part ->> 'en' ILIKE 'advertising' FROM watch.fn_heading_renderings('AE') WHERE id = v),
    'the wording is kept with its part and who approved it';
  ASSERT watch.fn_heading_rendering_set('AE', 35, 'NCL 11-2018', 4, 'صياغة تجربة', 'test: moved') = v, 'approving the same wording again moves it';
  ASSERT (SELECT part_no FROM watch.fn_heading_renderings('AE') WHERE id = v) = 4, 'it stands for the part now chosen';
  PERFORM watch.fn_heading_rendering_remove(v);
  ASSERT (SELECT count(*) FROM watch.fn_heading_renderings('AE') WHERE class_number = 35) = 4, 'removing it leaves the others';
END $$;
ROLLBACK;
\echo ALL 0241 TESTS PASSED
