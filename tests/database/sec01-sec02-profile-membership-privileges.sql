\set ON_ERROR_STOP on

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN
    CREATE ROLE anon NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN
    CREATE ROLE authenticated NOLOGIN;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN
    CREATE ROLE service_role NOLOGIN BYPASSRLS;
  END IF;
END;
$roles$;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid
LANGUAGE sql
STABLE
AS $function$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$function$;

CREATE SCHEMA IF NOT EXISTS private;

DROP TABLE IF EXISTS public.conversation_members CASCADE;
DROP TABLE IF EXISTS public.conversations CASCADE;
DROP TABLE IF EXISTS public.profiles CASCADE;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  username text NOT NULL,
  display_name text NOT NULL,
  bio text,
  avatar_path text,
  location text,
  profile_links jsonb,
  account_type text NOT NULL DEFAULT 'personal',
  account_status text NOT NULL DEFAULT 'active',
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE public.conversations (
  id uuid PRIMARY KEY,
  type text NOT NULL CHECK (type IN ('direct', 'group'))
);

CREATE TABLE public.conversation_members (
  conversation_id uuid NOT NULL REFERENCES public.conversations(id),
  user_id uuid NOT NULL REFERENCES public.profiles(id),
  role text NOT NULL DEFAULT 'member' CHECK (role IN ('member', 'admin')),
  joined_at timestamptz NOT NULL DEFAULT now(),
  left_at timestamptz,
  last_read_at timestamptz,
  PRIMARY KEY (conversation_id, user_id)
);

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversation_members ENABLE ROW LEVEL SECURITY;

CREATE POLICY profiles_select_active
ON public.profiles FOR SELECT TO authenticated
USING (account_status = 'active');

CREATE POLICY profiles_insert_self
ON public.profiles FOR INSERT TO authenticated
WITH CHECK ((SELECT auth.uid()) = id);

CREATE POLICY profiles_update_self
ON public.profiles FOR UPDATE TO authenticated
USING ((SELECT auth.uid()) = id)
WITH CHECK ((SELECT auth.uid()) = id);

CREATE POLICY conversation_members_select_member
ON public.conversation_members FOR SELECT TO authenticated
USING (true);

CREATE POLICY conversation_members_insert_self
ON public.conversation_members FOR INSERT TO authenticated
WITH CHECK ((SELECT auth.uid()) = user_id);

CREATE POLICY conversation_members_insert_creator_admin
ON public.conversation_members FOR INSERT TO authenticated
WITH CHECK (role = 'admin');

CREATE POLICY conversation_members_update_self_read
ON public.conversation_members FOR UPDATE TO authenticated
USING ((SELECT auth.uid()) = user_id)
WITH CHECK ((SELECT auth.uid()) = user_id);

CREATE POLICY conversation_members_delete_self
ON public.conversation_members FOR DELETE TO authenticated
USING ((SELECT auth.uid()) = user_id);

GRANT ALL PRIVILEGES ON TABLE
  public.profiles,
  public.conversations,
  public.conversation_members
TO service_role;

GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
GRANT USAGE ON SCHEMA auth TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;

\ir ../../supabase/migrations/20261214100000_harden_profile_and_conversation_membership_access.sql
\ir ../../supabase/migrations/20261215100000_require_active_profile_for_self_updates.sql
\ir ../../supabase/migrations/20261215110000_allow_profile_owner_status_read.sql
\ir ../../supabase/migrations/20261214120000_harden_group_membership_mutations.sql

DO $assertions$
BEGIN
  IF NOT has_table_privilege('authenticated', 'public.profiles', 'SELECT') THEN
    RAISE EXCEPTION 'authenticated profile SELECT was not retained';
  END IF;

  IF has_table_privilege('anon', 'public.profiles', 'SELECT') THEN
    RAISE EXCEPTION 'anon unexpectedly has profile SELECT';
  END IF;

  IF NOT has_column_privilege('authenticated', 'public.profiles', 'display_name', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.profiles', 'username', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.profiles', 'bio', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.profiles', 'avatar_path', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.profiles', 'location', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.profiles', 'profile_links', 'UPDATE') THEN
    RAISE EXCEPTION 'one or more intended profile update columns are not granted';
  END IF;

  IF has_column_privilege('authenticated', 'public.profiles', 'id', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.profiles', 'account_type', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.profiles', 'account_status', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.profiles', 'created_at', 'UPDATE')
     OR has_column_privilege('authenticated', 'public.profiles', 'updated_at', 'UPDATE') THEN
    RAISE EXCEPTION 'authenticated has an unintended privileged profile UPDATE grant';
  END IF;

  IF has_table_privilege('authenticated', 'public.profiles', 'INSERT') THEN
    RAISE EXCEPTION 'authenticated unexpectedly has profile INSERT';
  END IF;

  IF NOT has_table_privilege('authenticated', 'public.conversation_members', 'SELECT') THEN
    RAISE EXCEPTION 'authenticated conversation_members SELECT was not retained';
  END IF;

  IF has_table_privilege('authenticated', 'public.conversation_members', 'INSERT')
     OR has_table_privilege('authenticated', 'public.conversation_members', 'UPDATE')
     OR has_table_privilege('authenticated', 'public.conversation_members', 'DELETE') THEN
    RAISE EXCEPTION 'authenticated unexpectedly has direct membership write privileges';
  END IF;

  IF NOT has_table_privilege('service_role', 'public.profiles', 'UPDATE')
     OR NOT has_table_privilege('service_role', 'public.conversation_members', 'INSERT')
     OR NOT has_table_privilege('service_role', 'public.conversation_members', 'UPDATE')
     OR NOT has_table_privilege('service_role', 'public.conversation_members', 'DELETE') THEN
    RAISE EXCEPTION 'service_role privileges were unexpectedly changed';
  END IF;
END;
$assertions$;

INSERT INTO public.profiles (id, username, display_name)
VALUES
  ('00000000-0000-0000-0000-000000000001', 'admin-one', 'Admin One'),
  ('00000000-0000-0000-0000-000000000002', 'admin-two', 'Admin Two');

INSERT INTO public.profiles (id, username, display_name)
VALUES ('00000000-0000-0000-0000-000000000003', 'member-three', 'Member Three');

-- Disabled users cannot bypass the API boundary with direct profile updates.
UPDATE public.profiles
SET account_status = 'disabled'
WHERE id = '00000000-0000-0000-0000-000000000003';

SET ROLE authenticated;
SELECT set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000003',
  false
);
DO $disabled_profile_visibility$
DECLARE
  own_status text;
  other_profile_count integer;
BEGIN
  SELECT account_status
    INTO own_status
  FROM public.profiles
  WHERE id = '00000000-0000-0000-0000-000000000003';

  SELECT count(*)
    INTO other_profile_count
  FROM public.profiles
  WHERE id = '00000000-0000-0000-0000-000000000001';

  IF own_status IS DISTINCT FROM 'disabled' THEN
    RAISE EXCEPTION 'disabled account cannot read its own account status';
  END IF;

  IF other_profile_count <> 1 THEN
    RAISE EXCEPTION 'active profile visibility was unexpectedly changed';
  END IF;
END;
$disabled_profile_visibility$;
UPDATE public.profiles
SET display_name = 'Disabled User Changed Name'
WHERE id = '00000000-0000-0000-0000-000000000003';
RESET ROLE;

DO $disabled_profile_write$
BEGIN
  IF (SELECT display_name FROM public.profiles
      WHERE id = '00000000-0000-0000-0000-000000000003')
     <> 'Member Three' THEN
    RAISE EXCEPTION 'disabled account changed its profile through direct RLS access';
  END IF;
END;
$disabled_profile_write$;

-- Other users must not discover a disabled profile through the owner exception.
SET ROLE authenticated;
SELECT set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001',
  false
);
DO $disabled_profile_hidden_from_others$
DECLARE
  disabled_profile_count integer;
BEGIN
  SELECT count(*)
    INTO disabled_profile_count
  FROM public.profiles
  WHERE id = '00000000-0000-0000-0000-000000000003';

  IF disabled_profile_count <> 0 THEN
    RAISE EXCEPTION 'disabled profile is visible to another authenticated user';
  END IF;
END;
$disabled_profile_hidden_from_others$;
RESET ROLE;

-- Restore the fixture actor before later membership RPC cases reuse it.
UPDATE public.profiles
SET account_status = 'active'
WHERE id = '00000000-0000-0000-0000-000000000003';

-- Active users retain updates to the explicitly granted profile fields.
SET ROLE authenticated;
SELECT set_config(
  'request.jwt.claim.sub',
  '00000000-0000-0000-0000-000000000001',
  false
);
UPDATE public.profiles
SET display_name = 'Admin One Updated'
WHERE id = '00000000-0000-0000-0000-000000000001';
RESET ROLE;

DO $active_profile_write$
BEGIN
  IF (SELECT display_name FROM public.profiles
      WHERE id = '00000000-0000-0000-0000-000000000001')
     <> 'Admin One Updated' THEN
    RAISE EXCEPTION 'active account lost its intended profile update access';
  END IF;
END;
$active_profile_write$;

INSERT INTO public.conversations (id, type)
VALUES
  ('10000000-0000-0000-0000-000000000001', 'group'),
  ('10000000-0000-0000-0000-000000000002', 'group'),
  ('10000000-0000-0000-0000-000000000003', 'direct'),
  ('10000000-0000-0000-0000-000000000004', 'group');

INSERT INTO public.conversation_members (conversation_id, user_id, role)
VALUES
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000002', 'member');

INSERT INTO public.conversation_members (conversation_id, user_id, role)
VALUES
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000001', 'admin'),
  ('10000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000002', 'admin'),
  ('10000000-0000-0000-0000-000000000002', '00000000-0000-0000-0000-000000000001', 'admin'),
  ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001', 'admin'),
  ('10000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000001', 'admin'),
  ('10000000-0000-0000-0000-000000000004', '00000000-0000-0000-0000-000000000002', 'admin');

-- Service-role operations still work and a multi-admin group can lose one admin.
SET ROLE service_role;
UPDATE public.conversation_members
SET role = 'member'
WHERE conversation_id = '10000000-0000-0000-0000-000000000001'
  AND user_id = '00000000-0000-0000-0000-000000000001';
RESET ROLE;

-- The final active group admin cannot be demoted.
DO $last_admin_demotion$
BEGIN
  BEGIN
    SET LOCAL ROLE service_role;
    UPDATE public.conversation_members
    SET role = 'member'
    WHERE conversation_id = '10000000-0000-0000-0000-000000000002'
      AND user_id = '00000000-0000-0000-0000-000000000001';
    RESET ROLE;
    RAISE EXCEPTION 'last-admin demotion was not rejected';
  EXCEPTION
    WHEN check_violation THEN
      RESET ROLE;
      IF SQLERRM <> 'AGORE_LAST_GROUP_ADMIN' THEN
        RAISE;
      END IF;
  END;
END;
$last_admin_demotion$;

-- The final active group admin cannot leave or be deleted.
DO $last_admin_delete$
BEGIN
  BEGIN
    SET LOCAL ROLE service_role;
    DELETE FROM public.conversation_members
    WHERE conversation_id = '10000000-0000-0000-0000-000000000002'
      AND user_id = '00000000-0000-0000-0000-000000000001';
    RESET ROLE;
    RAISE EXCEPTION 'last-admin delete was not rejected';
  EXCEPTION
    WHEN check_violation THEN
      RESET ROLE;
      IF SQLERRM <> 'AGORE_LAST_GROUP_ADMIN' THEN
        RAISE;
      END IF;
  END;
END;
$last_admin_delete$;

-- Direct conversations do not use the group-admin invariant.
SET ROLE service_role;
UPDATE public.conversation_members
SET role = 'member'
WHERE conversation_id = '10000000-0000-0000-0000-000000000003'
  AND user_id = '00000000-0000-0000-0000-000000000001';
RESET ROLE;

DO $final_assertions$
BEGIN
  IF (SELECT role FROM public.conversation_members
      WHERE conversation_id = '10000000-0000-0000-0000-000000000002'
        AND user_id = '00000000-0000-0000-0000-000000000001') <> 'admin' THEN
    RAISE EXCEPTION 'last group admin role was unexpectedly changed';
  END IF;
END;
$final_assertions$;


-- Server-only RPCs enforce actor permissions and serialize membership changes.
DO $rpc_privileges$
BEGIN
  IF has_function_privilege('authenticated', 'public.agore_add_group_member(uuid,uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.agore_update_group_member_role(uuid,uuid,uuid,text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.agore_remove_group_member(uuid,uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'untrusted roles can execute group membership RPCs';
  END IF;

  IF NOT has_function_privilege('service_role', 'public.agore_add_group_member(uuid,uuid,uuid)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.agore_update_group_member_role(uuid,uuid,uuid,text)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.agore_remove_group_member(uuid,uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role cannot execute group membership RPCs';
  END IF;
END;
$rpc_privileges$;

SET ROLE service_role;
DO $rpc_authorization$
BEGIN
  BEGIN
    PERFORM public.agore_update_group_member_role(
      '10000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000001',
      'member'
    );
    RAISE EXCEPTION 'non-admin role update was not rejected';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;

  PERFORM public.agore_update_group_member_role(
    '10000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002',
    'admin'
  );

  PERFORM public.agore_update_group_member_role(
    '10000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000001',
    'member'
  );

  BEGIN
    PERFORM public.agore_update_group_member_role(
      '10000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000002',
      'member'
    );
    RAISE EXCEPTION 'last-admin RPC demotion was not rejected';
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM <> 'AGORE_LAST_GROUP_ADMIN' THEN
      RAISE;
    END IF;
  END;

  BEGIN
    PERFORM public.agore_add_group_member(
      '10000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000003'
    );
    RAISE EXCEPTION 'non-admin add-member RPC was not rejected';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;

  PERFORM public.agore_add_group_member(
    '10000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000003'
  );

  BEGIN
    PERFORM public.agore_remove_group_member(
      '10000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000002'
    );
    RAISE EXCEPTION 'non-admin removal RPC was not rejected';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    NULL;
  END;

  PERFORM public.agore_remove_group_member(
    '10000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000003'
  );

  BEGIN
    PERFORM public.agore_remove_group_member(
      '10000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000002'
    );
    RAISE EXCEPTION 'last-admin RPC removal was not rejected';
  EXCEPTION WHEN check_violation THEN
    IF SQLERRM <> 'AGORE_LAST_GROUP_ADMIN' THEN
      RAISE;
    END IF;
  END;

  PERFORM public.agore_remove_group_member(
    '10000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000001'
  );
END;
$rpc_authorization$;
RESET ROLE;

DO $rpc_assertions$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.conversation_members
    WHERE conversation_id = '10000000-0000-0000-0000-000000000002'
      AND user_id = '00000000-0000-0000-0000-000000000003'
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'removed group member remains active';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.conversation_members
    WHERE conversation_id = '10000000-0000-0000-0000-000000000002'
      AND user_id = '00000000-0000-0000-0000-000000000001'
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'member self-leave was not persisted';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.conversation_members
    WHERE conversation_id = '10000000-0000-0000-0000-000000000002'
      AND user_id = '00000000-0000-0000-0000-000000000002'
      AND role = 'admin'
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'the remaining group admin was unexpectedly changed';
  END IF;
END;
$rpc_assertions$;

\echo 'SEC-01/SEC-02 profile and membership privilege tests passed'
