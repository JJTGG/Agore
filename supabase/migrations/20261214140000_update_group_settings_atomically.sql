-- Update group settings only while the actor is still an active group admin.
-- Locking the parent conversation serializes this mutation with membership changes.
BEGIN;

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

REVOKE ALL ON FUNCTION public.agore_update_group_settings(uuid, uuid, text, text, boolean, boolean)
  FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_update_group_settings(uuid, uuid, text, text, boolean, boolean)
  TO service_role;

COMMIT;
