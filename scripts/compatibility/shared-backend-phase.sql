-- Proposed additive release prerequisite; NOT a canonical/applied migration.
-- Validate on a disposable Supabase stack and assign a CLI-generated
-- migration version before any production use. Only the server may call it.
BEGIN;
CREATE OR REPLACE FUNCTION public.agore_shared_backend_phase()
RETURNS text LANGUAGE sql STABLE SECURITY INVOKER SET search_path=pg_catalog
AS $function$
 SELECT CASE
   WHEN has_table_privilege('authenticated','public.follows','INSERT')
     AND has_table_privilege('authenticated','public.follows','DELETE')
     AND has_table_privilege('authenticated','public.blocks','DELETE')
     AND has_column_privilege('authenticated','public.profiles','updated_at','UPDATE')
     AND to_regprocedure('public.agore_create_follow(uuid,uuid)') IS NULL
     AND NOT EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public'
       AND tablename='profiles' AND policyname='agore_require_session_mfa')
     THEN 'legacy'
   WHEN NOT has_table_privilege('authenticated','public.follows','INSERT')
     AND NOT has_table_privilege('authenticated','public.follows','DELETE')
     AND NOT has_table_privilege('authenticated','public.blocks','DELETE')
     AND NOT has_column_privilege('authenticated','public.profiles','updated_at','UPDATE')
     AND NOT EXISTS (
       SELECT 1 FROM unnest(ARRAY[
         'public.agore_create_follow(uuid,uuid)',
         'public.agore_remove_follow(uuid,uuid)',
         'public.agore_block_user(uuid,uuid)',
         'public.agore_unblock_user(uuid,uuid)',
         'public.agore_create_group(uuid,text,text,uuid[])',
         'public.agore_create_direct_conversation(uuid,uuid)',
         'public.agore_add_group_member(uuid,uuid,uuid)',
         'public.agore_update_group_member_role(uuid,uuid,uuid,text)',
         'public.agore_remove_group_member(uuid,uuid,uuid)',
         'public.agore_update_group_settings(uuid,uuid,text,text,boolean,boolean)'
       ]) AS names(name)
       CROSS JOIN LATERAL (SELECT to_regprocedure(names.name) AS oid) AS rpc
       WHERE rpc.oid IS NULL
          OR NOT has_function_privilege('service_role',rpc.oid,'EXECUTE')
          OR has_function_privilege('authenticated',rpc.oid,'EXECUTE')
          OR has_function_privilege('anon',rpc.oid,'EXECUTE')
     )
     AND coalesce(has_function_privilege('authenticated',to_regprocedure('public.agore_feed_activity_page(text,integer,timestamptz,text,uuid)'),'EXECUTE'),false)
     AND coalesce(has_function_privilege('authenticated',to_regprocedure('public.agore_connection_page(uuid,text,integer,timestamptz,uuid)'),'EXECUTE'),false)
     AND to_regclass('public.agore_discoverable_profiles') IS NOT NULL
     AND to_regclass('public.agore_visible_social_profiles') IS NOT NULL
     AND to_regclass('public.agore_post_media_slot_uidx') IS NOT NULL
     AND to_regclass('public.agore_post_media_path_uidx') IS NOT NULL
     AND to_regclass('public.reports_one_non_dismissed_per_target_idx') IS NOT NULL
     AND EXISTS (SELECT 1 FROM pg_policies WHERE schemaname='public'
       AND tablename='profiles' AND policyname='agore_require_session_mfa'
       AND permissive='RESTRICTIVE')
     THEN 'v1'
   ELSE 'transition'
 END;
$function$;
REVOKE ALL ON FUNCTION public.agore_shared_backend_phase() FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.agore_shared_backend_phase() TO service_role;
COMMIT;
