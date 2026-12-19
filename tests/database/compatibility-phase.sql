-- Run only in a fresh disposable database, never against real Agoré data.
\set ON_ERROR_STOP on
DO $$
BEGIN
  IF current_database() <> 'agore_compat_ci' THEN
    RAISE EXCEPTION 'Compatibility fixture requires the disposable agore_compat_ci database';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role BYPASSRLS; END IF;
END $$;
CREATE TABLE public.profiles(id uuid, updated_at timestamptz);
CREATE TABLE public.follows(id uuid);
CREATE TABLE public.blocks(id uuid);
GRANT INSERT, DELETE ON public.follows TO authenticated;
GRANT DELETE ON public.blocks TO authenticated;
GRANT UPDATE(updated_at) ON public.profiles TO authenticated;
\ir ../../scripts/compatibility/shared-backend-phase.sql
DO $$
BEGIN
  IF public.agore_shared_backend_phase() <> 'legacy' THEN RAISE EXCEPTION 'Expected legacy'; END IF;
  IF has_function_privilege('anon','public.agore_shared_backend_phase()','EXECUTE')
     OR has_function_privilege('authenticated','public.agore_shared_backend_phase()','EXECUTE')
     OR NOT has_function_privilege('service_role','public.agore_shared_backend_phase()','EXECUTE')
  THEN RAISE EXCEPTION 'Contract probe exposed to an incorrect role'; END IF;
END $$;
REVOKE UPDATE(updated_at) ON public.profiles FROM authenticated;
DO $$ BEGIN IF public.agore_shared_backend_phase() <> 'transition' THEN RAISE EXCEPTION 'Partial migration not rejected'; END IF; END $$;
REVOKE INSERT,DELETE ON public.follows FROM authenticated;
REVOKE DELETE ON public.blocks FROM authenticated;
CREATE VIEW public.agore_discoverable_profiles AS SELECT id FROM public.profiles;
CREATE VIEW public.agore_visible_social_profiles AS SELECT id FROM public.profiles;
CREATE TABLE public.post_media(id uuid, path text);
CREATE UNIQUE INDEX agore_post_media_slot_uidx ON public.post_media(id);
CREATE UNIQUE INDEX agore_post_media_path_uidx ON public.post_media(path);
CREATE TABLE public.reports(id uuid);
CREATE UNIQUE INDEX reports_one_non_dismissed_per_target_idx ON public.reports(id);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
CREATE POLICY agore_require_session_mfa ON public.profiles AS RESTRICTIVE FOR ALL TO authenticated USING (true) WITH CHECK (true);
-- Stub signatures only. The actual RPC behavior is covered by separate
-- regression tests and the full Supabase replay release gate.
DO $$
DECLARE signature text;
BEGIN
 FOREACH signature IN ARRAY ARRAY[
 'agore_create_follow(uuid,uuid)','agore_remove_follow(uuid,uuid)',
 'agore_block_user(uuid,uuid)','agore_unblock_user(uuid,uuid)',
 'agore_create_group(uuid,text,text,uuid[])','agore_create_direct_conversation(uuid,uuid)',
 'agore_add_group_member(uuid,uuid,uuid)','agore_update_group_member_role(uuid,uuid,uuid,text)',
 'agore_remove_group_member(uuid,uuid,uuid)','agore_update_group_settings(uuid,uuid,text,text,boolean,boolean)',
 'agore_feed_activity_page(text,integer,timestamptz,text,uuid)','agore_connection_page(uuid,text,integer,timestamptz,uuid)'
 ] LOOP
   EXECUTE format('CREATE FUNCTION public.%s RETURNS boolean LANGUAGE sql AS %L',signature,'SELECT true');
   EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC',signature);
   EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO %I',signature,
     CASE WHEN signature LIKE '%_page(%' THEN 'authenticated' ELSE 'service_role' END);
 END LOOP;
END $$;
SET ROLE service_role;
DO $$ BEGIN IF public.agore_shared_backend_phase() <> 'v1' THEN RAISE EXCEPTION 'Expected v1'; END IF; END $$;
RESET ROLE;
GRANT EXECUTE ON FUNCTION public.agore_create_follow(uuid,uuid) TO authenticated;
DO $$ BEGIN IF public.agore_shared_backend_phase() <> 'transition' THEN RAISE EXCEPTION 'Unsafe mutator grant not rejected'; END IF; END $$;
