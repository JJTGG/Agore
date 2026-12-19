-- Enforce current actor status inside the existing service-only group RPCs.
-- Preserve normal group/member locking, permissions, block checks and errors.
-- Self-leave remains subject to existing membership and last-admin rules:
-- do not introduce an additional status barrier to withdrawing membership.
BEGIN;

CREATE OR REPLACE FUNCTION public.agore_add_group_member(
  p_conversation_id uuid,
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private
AS $function$
DECLARE
  target_conversation public.conversations%ROWTYPE;
  actor_role text;
  target_profile_id uuid;
  target_membership public.conversation_members%ROWTYPE;
  active_member_count integer;
  active_member_id uuid;
BEGIN
  SELECT * INTO target_conversation
  FROM public.conversations
  WHERE id = p_conversation_id
  FOR UPDATE;

  IF NOT FOUND OR target_conversation.type <> 'group' THEN
    RAISE EXCEPTION 'AGORE_GROUP_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  -- Hold the actor's profile against concurrent account-status updates
  -- until the group mutation commits or rolls back.
  PERFORM 1 FROM public.profiles
  WHERE id = p_actor_id AND account_status = 'active'
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_ACTOR_UNAVAILABLE' USING ERRCODE = '42501';
  END IF;

  SELECT role INTO actor_role
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_actor_id
    AND left_at IS NULL;

  IF actor_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'AGORE_GROUP_ADMIN_REQUIRED' USING ERRCODE = '42501';
  END IF;

  SELECT id INTO target_profile_id
  FROM public.profiles
  WHERE id = p_target_user_id
    AND account_status = 'active'
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_TARGET_UNAVAILABLE' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO target_membership
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_target_user_id
  FOR UPDATE;

  IF FOUND AND target_membership.left_at IS NULL THEN
    RAISE EXCEPTION 'AGORE_GROUP_MEMBER_EXISTS' USING ERRCODE = '23505';
  END IF;

  FOR active_member_id IN
    SELECT user_id
    FROM public.conversation_members
    WHERE conversation_id = p_conversation_id
      AND left_at IS NULL
    ORDER BY user_id
  LOOP
    PERFORM private.agore_lock_relationship_pair(
      active_member_id,
      p_target_user_id
    );
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM public.conversation_members AS member
    JOIN public.blocks AS block
      ON (
        (block.blocker_id = member.user_id AND block.blocked_id = p_target_user_id)
        OR
        (block.blocker_id = p_target_user_id AND block.blocked_id = member.user_id)
      )
    WHERE member.conversation_id = p_conversation_id
      AND member.left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'AGORE_GROUP_BLOCKED_MEMBER' USING ERRCODE = '42501';
  END IF;

  SELECT count(*) INTO active_member_count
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
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (p_conversation_id, p_target_user_id, 'member')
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

  -- Hold the actor's profile against concurrent account-status updates
  -- until the group mutation commits or rolls back.
  PERFORM 1 FROM public.profiles
  WHERE id = p_actor_id AND account_status = 'active'
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_ACTOR_UNAVAILABLE' USING ERRCODE = '42501';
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

  -- Administrative removal requires active status. Preserve the existing
  -- self-leave path, including the last-admin invariant.
  IF p_actor_id IS DISTINCT FROM p_target_user_id THEN
    -- Hold the actor's profile against concurrent account-status updates
    -- until the group mutation commits or rolls back.
    PERFORM 1 FROM public.profiles
    WHERE id = p_actor_id AND account_status = 'active'
    FOR SHARE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'AGORE_GROUP_ACTOR_UNAVAILABLE' USING ERRCODE = '42501';
    END IF;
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

CREATE OR REPLACE FUNCTION public.agore_update_group_settings(
  p_conversation_id uuid,
  p_actor_id uuid,
  p_name text,
  p_description text,
  p_set_name boolean,
  p_set_description boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  target_conversation public.conversations%ROWTYPE;
  actor_role text;
BEGIN
  IF NOT p_set_name AND NOT p_set_description THEN
    RAISE EXCEPTION 'AGORE_GROUP_SETTINGS_EMPTY' USING ERRCODE = '22023';
  END IF;

  IF p_set_name AND (
    p_name IS NULL OR length(btrim(p_name)) < 1 OR length(btrim(p_name)) > 80
  ) THEN
    RAISE EXCEPTION 'AGORE_GROUP_NAME_INVALID' USING ERRCODE = '22023';
  END IF;

  IF p_set_description AND p_description IS NOT NULL
     AND length(btrim(p_description)) > 500 THEN
    RAISE EXCEPTION 'AGORE_GROUP_DESCRIPTION_INVALID' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO target_conversation
  FROM public.conversations
  WHERE id = p_conversation_id
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_NOT_FOUND' USING ERRCODE = 'P0002';
  END IF;

  IF target_conversation.type <> 'group' THEN
    RAISE EXCEPTION 'AGORE_GROUP_SETTINGS_REQUIRE_GROUP' USING ERRCODE = '22023';
  END IF;

  -- Hold the actor's profile against concurrent account-status updates
  -- until the group mutation commits or rolls back.
  PERFORM 1 FROM public.profiles
  WHERE id = p_actor_id AND account_status = 'active'
  FOR SHARE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_GROUP_ACTOR_UNAVAILABLE' USING ERRCODE = '42501';
  END IF;

  SELECT role INTO actor_role
  FROM public.conversation_members
  WHERE conversation_id = p_conversation_id
    AND user_id = p_actor_id
    AND left_at IS NULL;

  IF actor_role IS DISTINCT FROM 'admin' THEN
    RAISE EXCEPTION 'AGORE_GROUP_ADMIN_REQUIRED' USING ERRCODE = '42501';
  END IF;

  UPDATE public.conversations
  SET name = CASE WHEN p_set_name THEN btrim(p_name) ELSE name END,
      description = CASE WHEN p_set_description THEN NULLIF(btrim(p_description), '') ELSE description END,
      updated_at = clock_timestamp()
  WHERE id = p_conversation_id
  RETURNING * INTO target_conversation;

  RETURN jsonb_build_object('conversation', to_jsonb(target_conversation));
END;
$function$;

REVOKE ALL ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid) TO service_role;

REVOKE ALL ON FUNCTION public.agore_update_group_member_role(uuid, uuid, uuid, text)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_update_group_member_role(uuid, uuid, uuid, text) TO service_role;

REVOKE ALL ON FUNCTION public.agore_remove_group_member(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_remove_group_member(uuid, uuid, uuid) TO service_role;

REVOKE ALL ON FUNCTION public.agore_update_group_settings(uuid, uuid, text, text, boolean, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_update_group_settings(uuid, uuid, text, text, boolean, boolean) TO service_role;

COMMIT;
