-- Serialize follow, block, and direct-message creation for each account pair.
BEGIN;

CREATE OR REPLACE FUNCTION public.agore_create_follow(
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private
AS $function$
DECLARE
  active_profile_count integer;
  created_at_value timestamptz;
  changed boolean := false;
BEGIN
  IF p_actor_id IS NULL OR p_target_user_id IS NULL OR p_actor_id = p_target_user_id THEN
    RAISE EXCEPTION 'AGORE_FOLLOW_INVALID_PAIR' USING ERRCODE = '22023';
  END IF;

  PERFORM private.agore_lock_relationship_pair(p_actor_id, p_target_user_id);

  PERFORM profile.id
  FROM public.profiles AS profile
  WHERE profile.id IN (p_actor_id, p_target_user_id)
  ORDER BY profile.id
  FOR SHARE;

  SELECT count(*) INTO active_profile_count
  FROM public.profiles
  WHERE id IN (p_actor_id, p_target_user_id)
    AND account_status = 'active';

  IF active_profile_count <> 2 THEN
    RAISE EXCEPTION 'AGORE_FOLLOW_USER_UNAVAILABLE' USING ERRCODE = 'P0002';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.blocks
    WHERE (blocker_id = p_actor_id AND blocked_id = p_target_user_id)
       OR (blocker_id = p_target_user_id AND blocked_id = p_actor_id)
  ) THEN
    RAISE EXCEPTION 'AGORE_RELATIONSHIP_BLOCKED' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.follows (follower_id, following_id)
  VALUES (p_actor_id, p_target_user_id)
  ON CONFLICT (follower_id, following_id) DO NOTHING
  RETURNING created_at INTO created_at_value;

  changed := FOUND;

  RETURN jsonb_build_object(
    'following', true,
    'changed', changed,
    'follow', CASE
      WHEN changed THEN jsonb_build_object(
        'follower_id', p_actor_id,
        'following_id', p_target_user_id,
        'created_at', created_at_value
      )
      ELSE NULL
    END
  );
END;
$function$;

CREATE OR REPLACE FUNCTION public.agore_block_user(
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public, private
AS $function$
DECLARE
  active_profile_count integer;
  created_at_value timestamptz;
  changed boolean := false;
BEGIN
  IF p_actor_id IS NULL OR p_target_user_id IS NULL OR p_actor_id = p_target_user_id THEN
    RAISE EXCEPTION 'AGORE_BLOCK_INVALID_PAIR' USING ERRCODE = '22023';
  END IF;

  PERFORM private.agore_lock_relationship_pair(p_actor_id, p_target_user_id);

  PERFORM profile.id
  FROM public.profiles AS profile
  WHERE profile.id IN (p_actor_id, p_target_user_id)
  ORDER BY profile.id
  FOR SHARE;

  SELECT count(*) INTO active_profile_count
  FROM public.profiles
  WHERE id IN (p_actor_id, p_target_user_id)
    AND account_status = 'active';

  IF active_profile_count <> 2 THEN
    RAISE EXCEPTION 'AGORE_BLOCK_USER_UNAVAILABLE' USING ERRCODE = 'P0002';
  END IF;

  INSERT INTO public.blocks (blocker_id, blocked_id)
  VALUES (p_actor_id, p_target_user_id)
  ON CONFLICT (blocker_id, blocked_id) DO NOTHING
  RETURNING created_at INTO created_at_value;

  changed := FOUND;

  -- The block and bilateral follow cleanup commit or roll back together.
  DELETE FROM public.follows
  WHERE (follower_id = p_actor_id AND following_id = p_target_user_id)
     OR (follower_id = p_target_user_id AND following_id = p_actor_id);

  RETURN jsonb_build_object(
    'blocked', true,
    'changed', changed,
    'block', CASE
      WHEN changed THEN jsonb_build_object(
        'blocker_id', p_actor_id,
        'blocked_id', p_target_user_id,
        'created_at', created_at_value
      )
      ELSE NULL
    END
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.agore_create_follow(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.agore_block_user(uuid, uuid)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_create_follow(uuid, uuid)
  TO service_role;
GRANT EXECUTE ON FUNCTION public.agore_block_user(uuid, uuid)
  TO service_role;

COMMIT;
