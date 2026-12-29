-- Serialize group membership changes against block mutations for every affected pair.
BEGIN;

CREATE SCHEMA IF NOT EXISTS private;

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

CREATE OR REPLACE FUNCTION public.agore_create_group(
  p_actor_id uuid,
  p_name text,
  p_description text,
  p_member_ids uuid[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private
AS $function$
DECLARE
  created_conversation public.conversations%ROWTYPE;
  participant_count integer;
  active_profile_count integer;
  participant_ids uuid[];
  first_index integer := 1;
  second_index integer;
BEGIN
  IF p_actor_id IS NULL
     OR p_name IS NULL
     OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 80
     OR char_length(coalesce(p_description, '')) > 500
     OR p_member_ids IS NULL
     OR cardinality(p_member_ids) NOT BETWEEN 1 AND 49
     OR array_position(p_member_ids, NULL) IS NOT NULL
     OR p_actor_id = ANY(p_member_ids) THEN
    RAISE EXCEPTION 'AGORE_GROUP_INVALID_INPUT' USING ERRCODE = '22023';
  END IF;

  SELECT count(DISTINCT member_id)
    INTO participant_count
  FROM unnest(p_member_ids) AS member_id;

  IF participant_count <> cardinality(p_member_ids) THEN
    RAISE EXCEPTION 'AGORE_GROUP_DUPLICATE_MEMBER' USING ERRCODE = '22023';
  END IF;

  PERFORM profile.id
  FROM public.profiles AS profile
  WHERE profile.id = ANY(array_append(p_member_ids, p_actor_id))
  ORDER BY profile.id
  FOR SHARE;

  SELECT count(*)
    INTO active_profile_count
  FROM public.profiles AS profile
  WHERE profile.id = ANY(array_append(p_member_ids, p_actor_id))
    AND profile.account_status = 'active';

  IF active_profile_count <> cardinality(p_member_ids) + 1 THEN
    RAISE EXCEPTION 'AGORE_GROUP_MEMBER_UNAVAILABLE' USING ERRCODE = 'P0002';
  END IF;

  SELECT array_agg(participant_id ORDER BY participant_id)
    INTO participant_ids
  FROM unnest(array_append(p_member_ids, p_actor_id)) AS participant_id;

  -- Acquire every unordered pair lock in deterministic order. This is
  -- intentionally O(n²): every participant pair is subject to block policy.
  WHILE first_index <= cardinality(participant_ids) LOOP
    second_index := first_index + 1;
    WHILE second_index <= cardinality(participant_ids) LOOP
      PERFORM private.agore_lock_relationship_pair(
        participant_ids[first_index],
        participant_ids[second_index]
      );
      second_index := second_index + 1;
    END LOOP;
    first_index := first_index + 1;
  END LOOP;

  IF EXISTS (
    SELECT 1
    FROM public.blocks AS block
    WHERE block.blocker_id = ANY(participant_ids)
      AND block.blocked_id = ANY(participant_ids)
  ) THEN
    RAISE EXCEPTION 'AGORE_GROUP_BLOCK_RELATIONSHIP' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.conversations (type, created_by, name, description)
  VALUES (
    'group',
    p_actor_id,
    btrim(p_name),
    nullif(btrim(coalesce(p_description, '')), '')
  )
  RETURNING * INTO created_conversation;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (created_conversation.id, p_actor_id, 'admin');

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  SELECT created_conversation.id, member_id, 'member'
  FROM unnest(p_member_ids) AS member_id;

  RETURN jsonb_build_object('conversation', to_jsonb(created_conversation));
END;
$function$;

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

REVOKE ALL ON FUNCTION public.agore_create_group(uuid, text, text, uuid[])
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_create_group(uuid, text, text, uuid[])
  TO service_role;
GRANT EXECUTE ON FUNCTION public.agore_add_group_member(uuid, uuid, uuid)
  TO service_role;

COMMIT;
