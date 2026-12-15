-- Restrict profile edits to explicitly user-editable fields.
-- Direct conversation_members writes are server-only; the trigger below
-- enforces the last-active-group-admin invariant inside PostgreSQL.

BEGIN;

REVOKE ALL PRIVILEGES
  ON TABLE public.profiles
  FROM PUBLIC, anon, authenticated;

-- Remove any column-level INSERT/UPDATE grants as table-level REVOKE does not
-- necessarily clear separately granted column privileges.
DO $revoke_profile_columns$
DECLARE
  profile_column record;
BEGIN
  FOR profile_column IN
    SELECT attribute.attname
    FROM pg_attribute AS attribute
    WHERE attribute.attrelid = 'public.profiles'::regclass
      AND attribute.attnum > 0
      AND NOT attribute.attisdropped
  LOOP
    EXECUTE format(
      'REVOKE INSERT (%1$I), UPDATE (%1$I) ON TABLE public.profiles FROM PUBLIC, anon, authenticated',
      profile_column.attname
    );
  END LOOP;
END;
$revoke_profile_columns$;

GRANT SELECT
  ON TABLE public.profiles
  TO authenticated;

GRANT UPDATE (
  display_name,
  username,
  bio,
  avatar_path,
  location,
  profile_links
)
  ON TABLE public.profiles
  TO authenticated;

-- A disabled account must not retain direct PostgREST profile-write access.
-- The API proxy is an additional boundary, not a replacement for RLS.
DROP POLICY IF EXISTS profiles_update_self
  ON public.profiles;

CREATE POLICY profiles_update_self
ON public.profiles
FOR UPDATE
TO authenticated
USING (
  (SELECT auth.uid()) = id
  AND account_status = 'active'
)
WITH CHECK (
  (SELECT auth.uid()) = id
  AND account_status = 'active'
);

-- Profile creation is performed by the authenticated onboarding route with
-- the service-role client. The direct self-insert policy is unnecessary.
DROP POLICY IF EXISTS profiles_insert_self
  ON public.profiles;

-- Conversation membership remains readable to authenticated participants,
-- but every mutation must use the trusted server-side routes.
REVOKE ALL PRIVILEGES
  ON TABLE public.conversation_members
  FROM PUBLIC, anon, authenticated;

GRANT SELECT
  ON TABLE public.conversation_members
  TO authenticated;

DROP POLICY IF EXISTS conversation_members_insert_self
  ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_insert_creator_admin
  ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_update_self_read
  ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_delete_self
  ON public.conversation_members;

CREATE OR REPLACE FUNCTION private.agore_guard_last_group_admin()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private
AS $function$
DECLARE
  target_conversation_id uuid;
  conversation_type text;
  remaining_admin_count integer;
  is_removing_active_admin boolean := false;
BEGIN
  target_conversation_id := OLD.conversation_id;

  IF TG_OP = 'DELETE' THEN
    is_removing_active_admin :=
      OLD.role = 'admin' AND OLD.left_at IS NULL;
  ELSE
    is_removing_active_admin :=
      OLD.role = 'admin'
      AND OLD.left_at IS NULL
      AND (NEW.role <> 'admin' OR NEW.left_at IS NOT NULL);
  END IF;

  IF NOT is_removing_active_admin THEN
    IF TG_OP = 'DELETE' THEN
      RETURN OLD;
    END IF;
    RETURN NEW;
  END IF;

  -- Serialize admin demotions/removals on the parent conversation row. This
  -- makes concurrent changes re-check the remaining-admin count after lock.
  SELECT conversation.type
    INTO conversation_type
  FROM public.conversations AS conversation
  WHERE conversation.id = target_conversation_id
  FOR UPDATE;

  IF conversation_type IS DISTINCT FROM 'group' THEN
    IF TG_OP = 'DELETE' THEN
      RETURN OLD;
    END IF;
    RETURN NEW;
  END IF;

  SELECT count(*)
    INTO remaining_admin_count
  FROM public.conversation_members AS member
  WHERE member.conversation_id = target_conversation_id
    AND member.role = 'admin'
    AND member.left_at IS NULL
    AND member.user_id <> OLD.user_id;

  IF remaining_admin_count = 0 THEN
    RAISE EXCEPTION 'AGORE_LAST_GROUP_ADMIN'
      USING
        ERRCODE = '23514',
        CONSTRAINT = 'conversation_members_last_admin_guard';
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;

  RETURN NEW;
END;
$function$;

REVOKE ALL
  ON FUNCTION private.agore_guard_last_group_admin()
  FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS conversation_members_last_admin_guard
  ON public.conversation_members;

CREATE TRIGGER conversation_members_last_admin_guard
BEFORE UPDATE OF role, left_at OR DELETE
ON public.conversation_members
FOR EACH ROW
EXECUTE FUNCTION private.agore_guard_last_group_admin();

COMMIT;
