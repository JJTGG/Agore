-- Recheck group-member block relationships inside the membership transaction.
BEGIN;

CREATE OR REPLACE FUNCTION private.agore_lock_relationship_pair(
  p_user_a uuid,
  p_user_b uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
BEGIN
  IF p_user_a IS NULL OR p_user_b IS NULL OR p_user_a = p_user_b THEN
    RAISE EXCEPTION 'AGORE_RELATIONSHIP_INVALID_PAIR' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended(
      LEAST(p_user_a::text, p_user_b::text) || ':' ||
      GREATEST(p_user_a::text, p_user_b::text),
      0
    )
  );
END;
$function$;

REVOKE ALL ON FUNCTION private.agore_lock_relationship_pair(uuid, uuid)
  FROM PUBLIC, anon, authenticated, service_role;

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

  -- Lock every active member/target pair in stable order. Block mutations
  -- use the same advisory key, so they cannot slip between this check and
  -- the membership insert.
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

REVOKE ALL ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid)
  TO service_role;

COMMIT;
