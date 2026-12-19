-- Create groups and all initial memberships as one authorized database transaction.
BEGIN;

CREATE OR REPLACE FUNCTION public.agore_create_group(
  p_actor_id uuid,
  p_name text,
  p_description text,
  p_member_ids uuid[]
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  created_conversation public.conversations%ROWTYPE;
  participant_count integer;
  active_profile_count integer;
BEGIN
  IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 80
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

  -- Lock every participant profile in stable order. A concurrent account
  -- suspension/deletion must wait until group creation commits or rolls back.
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

  -- A group cannot be created when any two selected participants have
  -- blocked one another, regardless of block direction.
  IF EXISTS (
    SELECT 1
    FROM public.blocks AS block
    WHERE block.blocker_id = ANY(array_append(p_member_ids, p_actor_id))
      AND block.blocked_id = ANY(array_append(p_member_ids, p_actor_id))
  ) THEN
    RAISE EXCEPTION 'AGORE_GROUP_BLOCK_RELATIONSHIP' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.conversations (
    type, created_by, name, description
  )
  VALUES (
    'group', p_actor_id, btrim(p_name), nullif(btrim(coalesce(p_description, '')), '')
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

REVOKE ALL ON FUNCTION public.agore_create_group(uuid, text, text, uuid[])
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_create_group(uuid, text, text, uuid[])
  TO service_role;

COMMIT;
