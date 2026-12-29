-- Ensure relationship and conversation mutations cannot bypass the trusted
-- service-role routes and the pair-serialized relationship RPCs.
BEGIN;

CREATE OR REPLACE FUNCTION public.agore_remove_follow(
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  changed boolean;
BEGIN
  IF p_actor_id IS NULL OR p_target_user_id IS NULL OR p_actor_id = p_target_user_id THEN
    RAISE EXCEPTION 'AGORE_FOLLOW_INVALID_PAIR' USING ERRCODE = '22023';
  END IF;

  PERFORM private.agore_lock_relationship_pair(p_actor_id, p_target_user_id);

  -- Removal must remain available for an active actor even if the target
  -- has been disabled or removed. Lock the actor against status changes.
  PERFORM 1 FROM public.profiles
  WHERE id = p_actor_id AND account_status = 'active'
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_RELATIONSHIP_ACTOR_UNAVAILABLE' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.follows
  WHERE follower_id = p_actor_id AND following_id = p_target_user_id;
  changed := FOUND;

  RETURN jsonb_build_object('following', false, 'changed', changed);
END;
$function$;

CREATE OR REPLACE FUNCTION public.agore_unblock_user(
  p_actor_id uuid,
  p_target_user_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = pg_catalog, public
AS $function$
DECLARE
  changed boolean;
BEGIN
  IF p_actor_id IS NULL OR p_target_user_id IS NULL OR p_actor_id = p_target_user_id THEN
    RAISE EXCEPTION 'AGORE_BLOCK_INVALID_PAIR' USING ERRCODE = '22023';
  END IF;

  PERFORM private.agore_lock_relationship_pair(p_actor_id, p_target_user_id);

  PERFORM 1 FROM public.profiles
  WHERE id = p_actor_id AND account_status = 'active'
  FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_RELATIONSHIP_ACTOR_UNAVAILABLE' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.blocks
  WHERE blocker_id = p_actor_id AND blocked_id = p_target_user_id;
  changed := FOUND;

  RETURN jsonb_build_object('blocked', false, 'changed', changed);
END;
$function$;

REVOKE ALL ON FUNCTION public.agore_remove_follow(uuid, uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.agore_unblock_user(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_remove_follow(uuid, uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.agore_unblock_user(uuid, uuid) TO service_role;

-- Preserve SELECT policies/grants (including Realtime read access) and
-- service_role privileges. Revoke any separately assigned column grants too.
REVOKE INSERT, UPDATE, DELETE ON TABLE public.follows, public.blocks, public.conversations
FROM PUBLIC, anon, authenticated;

DO $revoke_columns$
DECLARE
  target record;
BEGIN
  FOR target IN
    SELECT c.relname, a.attname
    FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname IN ('follows', 'blocks', 'conversations')
      AND a.attnum > 0 AND NOT a.attisdropped
  LOOP
    EXECUTE format(
      'REVOKE INSERT (%1$I), UPDATE (%1$I) ON TABLE public.%2$I FROM PUBLIC, anon, authenticated',
      target.attname, target.relname
    );
  END LOOP;
END;
$revoke_columns$;

-- Remove obsolete permissive write policies as defense in depth.
DROP POLICY IF EXISTS follows_insert_self ON public.follows;
DROP POLICY IF EXISTS follows_delete_self ON public.follows;
DROP POLICY IF EXISTS blocks_insert_self ON public.blocks;
DROP POLICY IF EXISTS blocks_delete_self ON public.blocks;
DROP POLICY IF EXISTS conversations_insert_self ON public.conversations;
DROP POLICY IF EXISTS conversations_update_group_creator ON public.conversations;

COMMIT;
