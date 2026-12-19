\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS storage;
CREATE SCHEMA IF NOT EXISTS realtime;
DO $roles$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END
$roles$;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $function$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$function$;
CREATE OR REPLACE FUNCTION auth.jwt() RETURNS jsonb LANGUAGE sql STABLE AS $function$
 SELECT coalesce(nullif(current_setting('request.jwt.claims',true),''),'{}')::jsonb
$function$;
GRANT USAGE ON SCHEMA auth,private,public,storage,realtime TO authenticated;
DROP TABLE IF EXISTS auth.mfa_factors CASCADE;
CREATE TABLE auth.mfa_factors (user_id uuid NOT NULL,status text NOT NULL, secret text NOT NULL);
INSERT INTO auth.mfa_factors VALUES
 ('00000000-0000-0000-0000-000000000001','verified','test-not-a-secret'),
 ('00000000-0000-0000-0000-000000000003','unverified','test-not-a-secret');
REVOKE ALL ON auth.mfa_factors FROM PUBLIC,anon,authenticated;
DO $setup$
DECLARE target text;
BEGIN
 FOREACH target IN ARRAY ARRAY[
 'public.profiles','public.posts','public.comments','public.post_media','public.comment_media','public.post_reactions','public.reposts','public.follows','public.blocks','public.profile_pinned_posts','public.conversations','public.conversation_members','public.messages','public.message_media','public.message_reactions','public.notifications','public.notification_preferences','public.user_settings','public.push_subscriptions','public.reports','storage.objects','realtime.messages']
 LOOP
  EXECUTE format('DROP TABLE IF EXISTS %s CASCADE',target);
  EXECUTE format('CREATE TABLE %s (id integer PRIMARY KEY)',target);
  EXECUTE format('INSERT INTO %s VALUES (1)',target);
  EXECUTE format('ALTER TABLE %s ENABLE ROW LEVEL SECURITY',target);
  EXECUTE format('GRANT SELECT, INSERT, UPDATE, DELETE ON %s TO authenticated',target);
  EXECUTE format('CREATE POLICY fixture_access ON %s FOR ALL TO authenticated USING (true) WITH CHECK (true)',target);
 END LOOP;
END
$setup$;
\ir ../../supabase/migrations/20261219120000_enforce_mfa_at_data_boundary.sql
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SELECT set_config('request.jwt.claims','{"aal":"aal1"}',true);
DO $assert$
DECLARE target record; row_count integer;
BEGIN
 FOR target IN SELECT schemaname,tablename FROM pg_policies WHERE policyname='agore_require_session_mfa'
 LOOP
  EXECUTE format('SELECT count(*) FROM %I.%I',target.schemaname,target.tablename) INTO row_count;
  IF row_count<>0 THEN RAISE EXCEPTION 'AAL1 data leak: %',target; END IF;
  BEGIN
   EXECUTE format('INSERT INTO %I.%I VALUES (2)',target.schemaname,target.tablename);
   RAISE EXCEPTION 'AAL1 write succeeded: %',target;
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  EXECUTE format('UPDATE %I.%I SET id=2',target.schemaname,target.tablename);
  GET DIAGNOSTICS row_count=ROW_COUNT;
  IF row_count<>0 THEN RAISE EXCEPTION 'AAL1 update succeeded: %',target; END IF;
  EXECUTE format('DELETE FROM %I.%I',target.schemaname,target.tablename);
  GET DIAGNOSTICS row_count=ROW_COUNT;
  IF row_count<>0 THEN RAISE EXCEPTION 'AAL1 delete succeeded: %',target; END IF;
 END LOOP;
 IF (SELECT count(*) FROM pg_policies WHERE policyname='agore_require_session_mfa')<>22 THEN RAISE EXCEPTION 'missing MFA policy'; END IF;
 IF has_table_privilege('authenticated','auth.mfa_factors','SELECT') THEN RAISE EXCEPTION 'factor secret privilege leak'; END IF;
END
$assert$;
SELECT set_config('request.jwt.claims','{"aal":"aal2"}',true);
DO $assert$ BEGIN
 IF NOT private.agore_session_satisfies_mfa() OR (SELECT count(*) FROM public.posts)<>1 THEN RAISE EXCEPTION 'ordinary AAL2 denied'; END IF;
 INSERT INTO public.posts VALUES (2);
END $assert$;
SELECT set_config('request.jwt.claims','{"aal":"aal1"}',true);
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
DO $assert$ BEGIN
 IF NOT private.agore_session_satisfies_mfa() OR (SELECT count(*) FROM public.posts)<>2 THEN RAISE EXCEPTION 'optional MFA account denied'; END IF;
END $assert$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
DO $assert$ BEGIN
 IF NOT private.agore_session_satisfies_mfa() THEN RAISE EXCEPTION 'unverified factor locked account'; END IF;
END $assert$;
SELECT set_config('request.jwt.claims','{}',true);
DO $assert$ BEGIN
 IF private.agore_session_satisfies_mfa() OR EXISTS(SELECT 1 FROM public.posts) THEN RAISE EXCEPTION 'missing assurance accepted'; END IF;
END $assert$;
RESET ROLE;
DO $assert$ BEGIN
 IF has_function_privilege('anon','private.agore_session_satisfies_mfa()','EXECUTE') THEN RAISE EXCEPTION 'anon MFA lookup leak'; END IF;
END $assert$;
ROLLBACK;
\echo SEC-13 data-plane MFA regressions passed
