-- 0239: an invitation to an office that is not on Meesam yet leaves its lines in the trademark's Timeline (plan row
-- 136; noticed 14 Dec 2026: the cross-border instruction of scenario 7 step 9 left no line). A cross-border
-- instruction between two accounts is already audited (0001); an invitation (0034) was not. One line when it is sent
-- and one when it closes (withdrawn by the sender, ended by Meesam after its period, or turned into an instruction
-- when the office joins). The line carries the state only: never the office's e-mail address or the message, because
-- every account that can open the trademark reads its Timeline. Earlier invitations get their lines too.
BEGIN;

CREATE FUNCTION core.trg_instruction_invite_timeline() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = core, platform, public, pg_temp AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO core.record_edit (record_id, user_id, account_id, table_name, changed)
    VALUES (NEW.record_id, NEW.invited_by_user_id, NEW.from_account_id, 'instruction_invite',
            jsonb_build_object('op', 'INSERT', 'before', NULL, 'after', jsonb_build_object('status', NEW.status)));
  ELSIF NEW.status IS DISTINCT FROM OLD.status THEN
    -- withdrawn: by the sender; ended and converted: by Meesam (no account)
    INSERT INTO core.record_edit (record_id, user_id, account_id, table_name, changed)
    VALUES (NEW.record_id, CASE WHEN NEW.status = 'withdrawn' THEN platform.current_user_id() END,
            CASE WHEN NEW.status = 'withdrawn' THEN NEW.from_account_id END, 'instruction_invite',
            jsonb_build_object('op', 'UPDATE', 'before', jsonb_build_object('status', OLD.status), 'after', jsonb_build_object('status', NEW.status)));
  END IF;
  RETURN NULL;
END $$;
CREATE TRIGGER instruction_invite_timeline AFTER INSERT OR UPDATE OF status ON core.instruction_invite
  FOR EACH ROW EXECUTE FUNCTION core.trg_instruction_invite_timeline();

-- the invitations sent before this migration
INSERT INTO core.record_edit (record_id, user_id, account_id, table_name, changed, created_at)
SELECT i.record_id, i.invited_by_user_id, i.from_account_id, 'instruction_invite',
       jsonb_build_object('op', 'INSERT', 'before', NULL, 'after', jsonb_build_object('status', 'pending')), i.created_at
  FROM core.instruction_invite i;
INSERT INTO core.record_edit (record_id, user_id, account_id, table_name, changed, created_at)
SELECT i.record_id, NULL, CASE WHEN i.status = 'withdrawn' THEN i.from_account_id END, 'instruction_invite',
       jsonb_build_object('op', 'UPDATE', 'before', jsonb_build_object('status', 'pending'), 'after', jsonb_build_object('status', i.status)), i.closed_at
  FROM core.instruction_invite i WHERE i.status <> 'pending' AND i.closed_at IS NOT NULL;

COMMIT;
