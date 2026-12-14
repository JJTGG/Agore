-- Create or retrieve direct conversations and both memberships atomically.
BEGIN;

-- Shared transaction-scoped lock for all mutations involving the same
-- unordered pair of accounts. Hash collisions only serialize unrelated pairs.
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

CREATE OR REPLACE FUNCTION public.agore_create_direct_conversation(
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  actor_profile public.profiles%ROWTYPE;
  target_profile public.profiles%ROWTYPE;
  target_message_audience text;
  participant_a uuid;
  participant_b uuid;
  existing_conversation public.conversations%ROWTYPE;
  created_conversation public.conversations%ROWTYPE;
BEGIN
  IF p_actor_id IS NULL OR p_target_user_id IS NULL OR p_actor_id = p_target_user_id THEN
    RAISE EXCEPTION 'AGORE_DM_INVALID_PARTICIPANTS' USING ERRCODE = '22023';
  END IF;

  -- Serialize with block/follow mutations for this exact account pair.
  PERFORM private.agore_lock_relationship_pair(p_actor_id, p_target_user_id);

  -- Lock profiles in a stable order so account-status changes cannot race
  -- the validation and creation transaction.
  PERFORM profile.id
  FROM public.profiles AS profile
  WHERE profile.id IN (p_actor_id, p_target_user_id)
  ORDER BY profile.id
  FOR SHARE;

  SELECT * INTO actor_profile
  FROM public.profiles
  WHERE id = p_actor_id AND account_status = 'active';

  SELECT * INTO target_profile
  FROM public.profiles
  WHERE id = p_target_user_id AND account_status = 'active';

  IF actor_profile.id IS NULL OR target_profile.id IS NULL THEN
    RAISE EXCEPTION 'AGORE_DM_USER_UNAVAILABLE' USING ERRCODE = 'P0002';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.blocks
    WHERE (blocker_id = p_actor_id AND blocked_id = p_target_user_id)
       OR (blocker_id = p_target_user_id AND blocked_id = p_actor_id)
  ) THEN
    RAISE EXCEPTION 'AGORE_DM_BLOCKED' USING ERRCODE = '42501';
  END IF;

  participant_a := LEAST(p_actor_id, p_target_user_id);
  participant_b := GREATEST(p_actor_id, p_target_user_id);

  -- Return an existing eligible conversation before applying first-contact
  -- privacy rules, preserving the established route behavior.
  SELECT * INTO existing_conversation
  FROM public.conversations
  WHERE type = 'direct'
    AND direct_participant_a = participant_a
    AND direct_participant_b = participant_b;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'conversation', jsonb_build_object(
        'id', existing_conversation.id,
        'type', existing_conversation.type,
        'created_by', existing_conversation.created_by,
        'direct_participant_a', existing_conversation.direct_participant_a,
        'direct_participant_b', existing_conversation.direct_participant_b,
        'created_at', existing_conversation.created_at,
        'updated_at', existing_conversation.updated_at,
        'last_message_at', existing_conversation.last_message_at
      ),
      'participant', jsonb_build_object(
        'id', target_profile.id,
        'display_name', target_profile.display_name,
        'username', target_profile.username,
        'avatar_path', target_profile.avatar_path,
        'account_status', target_profile.account_status
      ),
      'created', false
    );
  END IF;

  SELECT settings.allow_messages_from
    INTO target_message_audience
  FROM public.user_settings AS settings
  WHERE settings.user_id = p_target_user_id
  FOR SHARE;

  target_message_audience := coalesce(target_message_audience, 'everyone');

  IF target_message_audience = 'followers' THEN
    -- Lock an existing follow row against concurrent unfollow until commit.
    PERFORM 1
    FROM public.follows
    WHERE follower_id = p_actor_id
      AND following_id = p_target_user_id
    FOR KEY SHARE;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'AGORE_DM_FOLLOWER_ONLY' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- A unique-constraint race is recovered inside the transaction. The
  -- winning transaction creates both memberships before it becomes visible.
  BEGIN
    INSERT INTO public.conversations (
      type,
      created_by,
      direct_participant_a,
      direct_participant_b
    )
    VALUES (
      'direct',
      p_actor_id,
      participant_a,
      participant_b
    )
    RETURNING * INTO created_conversation;
  EXCEPTION WHEN unique_violation THEN
    SELECT * INTO existing_conversation
    FROM public.conversations
    WHERE type = 'direct'
      AND direct_participant_a = participant_a
      AND direct_participant_b = participant_b;

    IF NOT FOUND THEN
      RAISE;
    END IF;

    RETURN jsonb_build_object(
      'conversation', jsonb_build_object(
        'id', existing_conversation.id,
        'type', existing_conversation.type,
        'created_by', existing_conversation.created_by,
        'direct_participant_a', existing_conversation.direct_participant_a,
        'direct_participant_b', existing_conversation.direct_participant_b,
        'created_at', existing_conversation.created_at,
        'updated_at', existing_conversation.updated_at,
        'last_message_at', existing_conversation.last_message_at
      ),
      'participant', jsonb_build_object(
        'id', target_profile.id,
        'display_name', target_profile.display_name,
        'username', target_profile.username,
        'avatar_path', target_profile.avatar_path,
        'account_status', target_profile.account_status
      ),
      'created', false
    );
  END;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES
    (created_conversation.id, p_actor_id, 'member'),
    (created_conversation.id, p_target_user_id, 'member');

  RETURN jsonb_build_object(
    'conversation', jsonb_build_object(
      'id', created_conversation.id,
      'type', created_conversation.type,
      'created_by', created_conversation.created_by,
      'direct_participant_a', created_conversation.direct_participant_a,
      'direct_participant_b', created_conversation.direct_participant_b,
      'created_at', created_conversation.created_at,
      'updated_at', created_conversation.updated_at,
      'last_message_at', created_conversation.last_message_at
    ),
    'participant', jsonb_build_object(
      'id', target_profile.id,
      'display_name', target_profile.display_name,
      'username', target_profile.username,
      'avatar_path', target_profile.avatar_path,
      'account_status', target_profile.account_status
    ),
    'created', true
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.agore_create_direct_conversation(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_create_direct_conversation(uuid, uuid)
  TO service_role;

COMMIT;
