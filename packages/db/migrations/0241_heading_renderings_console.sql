-- 0241: the console page that approves a registry's own wording of a class heading's part (plan row 105). Until now
-- only class 35 of the UAE was paired, by the migration that carried the Founder's own pairing (0209). The rule stays:
-- Meesam never works a pairing out by itself; a person approves each wording as one part of one edition's official
-- heading (Founder, 12 Dec 2026). The watch operations lead or a System Administrator only; who approved is kept.
BEGIN;

ALTER TABLE registry.nice_heading_rendering ADD COLUMN approved_by_user_id uuid NULL REFERENCES core.app_user(id);

-- The parts of one class heading of one edition, as WIPO issued it: the text between its semicolons, in each language held.
CREATE FUNCTION watch.fn_heading_parts(p_edition text, p_class integer) RETURNS TABLE (part_no integer, part jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = registry, watch, public, pg_temp AS $$
  SELECT n.i::int, (SELECT jsonb_object_agg(l.key, btrim((string_to_array(l.value, ';'))[n.i])) FROM jsonb_each_text(e.heading) l
                     WHERE btrim(COALESCE((string_to_array(l.value, ';'))[n.i], '')) <> '')
    FROM registry.nice_heading_edition e
   CROSS JOIN LATERAL generate_series(1, COALESCE(array_length(string_to_array(COALESCE(e.heading ->> 'en', e.heading ->> 'fr'), ';'), 1), 0)) AS n(i)
   WHERE e.edition = p_edition AND e.class_number = p_class
   ORDER BY n.i
$$;

-- The editions held and the classes each has a heading for.
CREATE FUNCTION watch.fn_heading_editions() RETURNS TABLE (edition text, classes integer[])
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = registry, public, pg_temp AS $$
  SELECT e.edition, array_agg(e.class_number ORDER BY e.class_number) FROM registry.nice_heading_edition e GROUP BY e.edition ORDER BY e.edition
$$;

-- The wordings approved so far, each with the official part it stands for.
CREATE FUNCTION watch.fn_heading_renderings(p_registry_code text)
RETURNS TABLE (id uuid, class_number integer, edition text, part_no integer, wording text, approved_note text, approved_by text, created_at timestamptz, part jsonb)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = registry, watch, core, public, pg_temp AS $$
  SELECT r.id, r.class_number, r.edition, r.part_no, r.wording, r.approved_note, u.name, r.created_at,
         (SELECT p.part FROM watch.fn_heading_parts(r.edition, r.class_number) p WHERE p.part_no = r.part_no)
    FROM registry.nice_heading_rendering r LEFT JOIN core.app_user u ON u.id = r.approved_by_user_id
   WHERE r.registry_code = upper(btrim(p_registry_code))
   ORDER BY r.class_number, r.part_no, r.wording
$$;

-- A person approves one wording as one part. The same wording of the same class is approved once: approving it again
-- moves it to the part now chosen.
CREATE FUNCTION watch.fn_heading_rendering_set(p_registry_code text, p_class integer, p_edition text, p_part integer, p_wording text, p_note text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path = registry, watch, core, platform, public, pg_temp AS $$
DECLARE v_me uuid := platform.current_user_id(); v_code text := upper(btrim(COALESCE(p_registry_code, '')));
        v_wording text := btrim(regexp_replace(COALESCE(p_wording, ''), '\s+', ' ', 'g')); v_key text; v_note text := btrim(COALESCE(p_note, '')); v_id uuid;
BEGIN
  IF NOT (platform.fn_staff_roles(v_me) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM registry.registry g WHERE g.code = v_code) THEN RAISE EXCEPTION 'no such registry' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM watch.fn_heading_parts(p_edition, p_class) p WHERE p.part_no = p_part) THEN
    RAISE EXCEPTION 'that edition has no such part of that class heading' USING ERRCODE = 'P0002';
  END IF;
  v_key := watch.fn_goods_key(v_wording);
  IF v_key IS NULL OR length(v_wording) > 300 THEN RAISE EXCEPTION 'a wording is required' USING ERRCODE = '22023'; END IF;
  IF v_note = '' THEN RAISE EXCEPTION 'say on what the pairing rests' USING ERRCODE = '22023'; END IF;
  INSERT INTO registry.nice_heading_rendering (registry_code, class_number, edition, part_no, wording, key, approved_note, approved_by_user_id)
  VALUES (v_code, p_class, p_edition, p_part, v_wording, v_key, left(v_note, 500), v_me)
  ON CONFLICT (class_number, key) DO UPDATE SET edition = EXCLUDED.edition, part_no = EXCLUDED.part_no, wording = EXCLUDED.wording,
                                                approved_note = EXCLUDED.approved_note, approved_by_user_id = EXCLUDED.approved_by_user_id
  RETURNING id INTO v_id;
  RETURN v_id;
END $$;

CREATE FUNCTION watch.fn_heading_rendering_remove(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = registry, watch, platform, public, pg_temp AS $$
BEGIN
  IF NOT (platform.fn_staff_roles(platform.current_user_id()) && ARRAY['system_admin', 'watch_lead']) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  DELETE FROM registry.nice_heading_rendering WHERE id = p_id;
END $$;

REVOKE EXECUTE ON FUNCTION watch.fn_heading_parts(text, integer), watch.fn_heading_editions(), watch.fn_heading_renderings(text),
  watch.fn_heading_rendering_set(text, integer, text, integer, text, text), watch.fn_heading_rendering_remove(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION watch.fn_heading_parts(text, integer), watch.fn_heading_editions(), watch.fn_heading_renderings(text),
  watch.fn_heading_rendering_set(text, integer, text, integer, text, text), watch.fn_heading_rendering_remove(uuid) TO meesam_staff, meesam_admin;

COMMIT;
