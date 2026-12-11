-- 0199: screenshots with a feedback note (Founder, 11 Dec 2026: "add option of dropping screenshots in the feedback").
-- The pictures live in the documents bucket (never in the database); the note keeps where they are:
--   attachments = [{"key": "<object key>", "name": "<file name>", "type": "<content type>", "size": <bytes>}, ...]
-- Only the note's own writer attaches, once, within ten minutes of writing it, three pictures at most. Staff read.
BEGIN;

ALTER TABLE platform.feedback ADD COLUMN attachments jsonb NOT NULL DEFAULT '[]'::jsonb
  CHECK (jsonb_typeof(attachments) = 'array' AND jsonb_array_length(attachments) <= 3);

CREATE FUNCTION platform.fn_feedback_attach(p_id uuid, p_files jsonb) RETURNS boolean
LANGUAGE plpgsql SECURITY DEFINER SET search_path = platform, core, public, pg_temp AS $$
DECLARE n integer;
BEGIN
  IF platform.current_user_id() IS NULL THEN RAISE EXCEPTION 'not signed in' USING ERRCODE = '42501'; END IF;
  IF jsonb_typeof(p_files) <> 'array' OR jsonb_array_length(p_files) NOT BETWEEN 1 AND 3
     OR EXISTS (SELECT 1 FROM jsonb_array_elements(p_files) f WHERE COALESCE(f ->> 'key', '') !~ ('^_feedback/' || p_id::text || '/[0-9]\.(png|jpg|webp)$'))
  THEN RAISE EXCEPTION 'one to three pictures of this note' USING ERRCODE = '22023'; END IF;
  UPDATE platform.feedback SET attachments = p_files
   WHERE id = p_id AND user_id = platform.current_user_id() AND attachments = '[]'::jsonb AND created_at > now() - interval '10 minutes';
  GET DIAGNOSTICS n = ROW_COUNT;
  RETURN n = 1;
END $$;
REVOKE EXECUTE ON FUNCTION platform.fn_feedback_attach(uuid, jsonb) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION platform.fn_feedback_attach(uuid, jsonb) TO meesam_app;

COMMIT;
