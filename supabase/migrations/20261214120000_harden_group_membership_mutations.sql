-- Serialize group membership mutations and authorize them at the database boundary.
-- The actor ID is supplied only by the authenticated server route using service_role.
BEGIN;

CREATE OR REPLACE FUNCTION public.agore_add_group_member(
  p_conversation_id uuid,
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  target_conversation public.conversations%ROWTYPE;
  actor_role text;
  target_profile_id uuid;
  target_membership public.conversation_members%ROWTYPE;
  active_member_count integer;
BEGIN
  SELECT *
    INTO target_conversation
  FROM public.conversations
  WHERE id = p_conversation_id
  FOR UPDATE;

  IF NOT FOUND OR target_conversation.type <> 'group' THEN
    RAISE EXCEPTION 'AGORE_GROUP_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  SELECT role
    INTO actor_role
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_actor_id
    AND left_at IS NULL;

  IF actor_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'AGORE_GROUP_ADMIN_REQUIRED' USING ERRCODE = '42501';
  END IF;

  SELECT id
    INTO target_profile_id
  FROM public.profiles
  WHERE id = p_target_user_id
    AND account_status = 'active';

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_TARGET_UNAVAILABLE' USING ERRCODE = 'P0002';
  END IF;

  SELECT *
    INTO target_membership
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_target_user_id
  FOR UPDATE;

  IF FOUND AND target_membership.left_at IS NULL THEN
    RAISE EXCEPTION 'AGORE_GROUP_MEMBER_EXISTS' USING ERRCODE = '23505';
  END IF;

  SELECT count(*)
    INTO active_member_count
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND left_at IS NULL;

  IF active_member_count >= 50 THEN
    RAISE EXCEPTION 'AGORE_GROUP_MEMBER_LIMIT' USING ERRCODE = '23514';
  END IF;

  IF target_membership.conversation_id IS NOT NULL THEN
    UPDATE public.conversation_members
    SET role = 'member',
        joined_at = clock_timestamp(),
        left_at = NULL,
        last_read_at = NULL
    WHERE conversation_id = p_conversation_id
      AND user_id = p_target_user_id
    RETURNING * INTO target_membership;
  ELSE
    INSERT INTO public.conversation_members (
      conversation_id,
      user_id,
      role
    )
    VALUES (
      p_conversation_id,
      p_target_user_id,
      'member'
    )
    RETURNING * INTO target_membership;
  END IF;

  RETURN jsonb_build_object('member', to_jsonb(target_membership));
END;
$function$;

CREATE OR REPLACE FUNCTION public.agore_update_group_member_role(
  p_conversation_id uuid,
  p_actor_id uuid,
  p_target_user_id uuid,
  p_role text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  target_conversation public.conversations%ROWTYPE;
  actor_role text;
  target_membership public.conversation_members%ROWTYPE;
  membership_changed boolean;
BEGIN
  IF p_role NOT IN ('admin', 'member') THEN
    RAISE EXCEPTION 'AGORE_INVALID_GROUP_ROLE' USING ERRCODE = '22023';
  END IF;

  SELECT *
    INTO target_conversation
  FROM public.conversations
  WHERE id = p_conversation_id
  FOR UPDATE;

  IF NOT FOUND OR target_conversation.type <> 'group' THEN
    RAISE EXCEPTION 'AGORE_GROUP_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  SELECT role
    INTO actor_role
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_actor_id
    AND left_at IS NULL;

  IF actor_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'AGORE_GROUP_ADMIN_REQUIRED' USING ERRCODE = '42501';
  END IF;

  SELECT *
    INTO target_membership
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_target_user_id
    AND left_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_MEMBER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  membership_changed := target_membership.role IS DISTINCT FROM p_role;

  IF membership_changed THEN
    UPDATE public.conversation_members
    SET role = p_role
    WHERE conversation_id = p_conversation_id
      AND user_id = p_target_user_id
      AND left_at IS NULL
    RETURNING * INTO target_membership;
  END IF;

  RETURN jsonb_build_object(
    'member', to_jsonb(target_membership),
    'changed', membership_changed
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.agore_remove_group_member(
  p_conversation_id uuid,
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  target_conversation public.conversations%ROWTYPE;
  actor_role text;
  target_membership public.conversation_members%ROWTYPE;
BEGIN
  SELECT *
    INTO target_conversation
  FROM public.conversations
  WHERE id = p_conversation_id
  FOR UPDATE;

  IF NOT FOUND OR target_conversation.type <> 'group' THEN
    RAISE EXCEPTION 'AGORE_GROUP_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  SELECT role
    INTO actor_role
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_actor_id
    AND left_at IS NULL;

  IF actor_role IS NULL THEN
    RAISE EXCEPTION 'AGORE_GROUP_ACTOR_NOT_MEMBER' USING ERRCODE = '42501';
  END IF;

  IF p_actor_id <> p_target_user_id AND actor_role <> 'admin' THEN
    RAISE EXCEPTION 'AGORE_GROUP_ADMIN_REQUIRED' USING ERRCODE = '42501';
  END IF;

  SELECT *
    INTO target_membership
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_target_user_id
    AND left_at IS NULL
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_MEMBER_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.conversation_members
  SET left_at = clock_timestamp(),
      last_read_at = NULL
  WHERE conversation_id = p_conversation_id
    AND user_id = p_target_user_id
    AND left_at IS NULL
  RETURNING * INTO target_membership;

  RETURN jsonb_build_object(
    'member', to_jsonb(target_membership),
    'left', p_actor_id = p_target_user_id
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.agore_update_group_member_role(uuid, uuid, uuid, text)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.agore_remove_group_member(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.agore_update_group_member_role(uuid, uuid, uuid, text)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.agore_remove_group_member(uuid, uuid, uuid)
  TO service_role;

COMMIT;
