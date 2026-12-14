\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS private;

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

DROP TABLE IF EXISTS public.conversation_members CASCADE;
DROP TABLE IF EXISTS public.conversations CASCADE;
DROP TABLE IF EXISTS public.blocks CASCADE;
DROP TABLE IF EXISTS public.profiles CASCADE;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  account_status text NOT NULL DEFAULT 'active'
);
CREATE TABLE public.blocks (
  blocker_id uuid NOT NULL REFERENCES public.profiles(id),
  blocked_id uuid NOT NULL REFERENCES public.profiles(id),
  PRIMARY KEY (blocker_id, blocked_id)
);
CREATE TABLE public.conversations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  type text NOT NULL,
  created_by uuid NOT NULL REFERENCES public.profiles(id),
  name text,
  description text,
  image_path text,
  last_message_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE public.conversation_members (
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES public.profiles(id),
  role text NOT NULL,
  joined_at timestamptz NOT NULL DEFAULT now(),
  left_at timestamptz,
  last_read_at timestamptz,
  PRIMARY KEY (conversation_id, user_id)
);

INSERT INTO public.profiles (id) VALUES
  ('00000000-0000-0000-0000-000000000001'),
  ('00000000-0000-0000-0000-000000000002'),
  ('00000000-0000-0000-0000-000000000003'),
  ('00000000-0000-0000-0000-000000000004');

\ir ../../supabase/migrations/20261214130000_create_groups_atomically.sql
\ir ../../supabase/migrations/20261214170000_harden_group_add_block_checks.sql

DO $checks$
DECLARE
  result jsonb;
  group_id uuid;
BEGIN
  SET LOCAL ROLE service_role;
  result := public.agore_create_group(
    '00000000-0000-0000-0000-000000000001',
    'Atomic group',
    'Created in one transaction',
    ARRAY[
      '00000000-0000-0000-0000-000000000002'::uuid,
      '00000000-0000-0000-0000-000000000003'::uuid
    ]
  );
  group_id := (result->'conversation'->>'id')::uuid;
  RESET ROLE;

  IF (SELECT count(*) FROM public.conversation_members WHERE conversation_id = group_id) <> 3 THEN
    RAISE EXCEPTION 'group creation did not create all memberships';
  END IF;
  IF (SELECT count(*) FROM public.conversation_members WHERE conversation_id = group_id AND role = 'admin') <> 1 THEN
    RAISE EXCEPTION 'group creator is not the sole initial admin';
  END IF;

  BEGIN
    PERFORM public.agore_create_group(
      '00000000-0000-0000-0000-000000000001',
      'Duplicate group',
      '',
      ARRAY[
        '00000000-0000-0000-0000-000000000002'::uuid,
        '00000000-0000-0000-0000-000000000002'::uuid
      ]
    );
    RAISE EXCEPTION 'duplicate members were accepted';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_create_group(
      '00000000-0000-0000-0000-000000000001',
      'Self group',
      '',
      ARRAY['00000000-0000-0000-0000-000000000001'::uuid]
    );
    RAISE EXCEPTION 'creator was accepted as a selected member';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;

  INSERT INTO public.blocks (blocker_id, blocked_id)
  VALUES (
    '00000000-0000-0000-0000-000000000003',
    '00000000-0000-0000-0000-000000000004'
  );

  BEGIN
    PERFORM public.agore_create_group(
      '00000000-0000-0000-0000-000000000001',
      'Blocked group',
      '',
      ARRAY[
        '00000000-0000-0000-0000-000000000003'::uuid,
        '00000000-0000-0000-0000-000000000004'::uuid
      ]
    );
    RAISE EXCEPTION 'blocked participants were accepted';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  UPDATE public.profiles
  SET account_status = 'disabled'
  WHERE id = '00000000-0000-0000-0000-000000000004';

  BEGIN
    PERFORM public.agore_create_group(
      '00000000-0000-0000-0000-000000000001',
      'Disabled member group',
      '',
      ARRAY['00000000-0000-0000-0000-000000000004'::uuid]
    );
    RAISE EXCEPTION 'disabled profile was accepted';
  EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL;
  END;

  IF (SELECT count(*) FROM public.conversations WHERE name IN ('Duplicate group', 'Self group', 'Blocked group', 'Disabled member group')) <> 0 THEN
    RAISE EXCEPTION 'failed group creation left partial conversation rows';
  END IF;

END;
$checks$;

DO $privileges$
BEGIN
  IF has_function_privilege('anon', 'public.agore_create_group(uuid,text,text,uuid[])', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.agore_create_group(uuid,text,text,uuid[])', 'EXECUTE') THEN
    RAISE EXCEPTION 'untrusted role can execute group creation RPC';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.agore_create_group(uuid,text,text,uuid[])', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role cannot execute group creation RPC';
  END IF;
END;
$privileges$;

\echo 'SEC-03 atomic group creation tests passed'


-- Group settings are authorized and updated atomically inside PostgreSQL.
INSERT INTO public.conversations (id, type, created_by, name, description)
VALUES
  ('10000000-0000-0000-0000-000000000010', 'group', '00000000-0000-0000-0000-000000000001', 'Before', 'Before description'),
  ('10000000-0000-0000-0000-000000000011', 'direct', '00000000-0000-0000-0000-000000000001', NULL, NULL);

INSERT INTO public.conversation_members (conversation_id, user_id, role, left_at)
VALUES
  ('10000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000001', 'admin', NULL),
  ('10000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000002', 'member', NULL),
  ('10000000-0000-0000-0000-000000000010', '00000000-0000-0000-0000-000000000003', 'admin', now()),
  ('10000000-0000-0000-0000-000000000011', '00000000-0000-0000-0000-000000000001', 'admin', NULL);

\ir ../../supabase/migrations/20261214140000_update_group_settings_atomically.sql

DO $group_settings$
DECLARE
  result jsonb;
  saved_name text;
  saved_description text;
BEGIN
  SET LOCAL ROLE service_role;
  result := public.agore_update_group_settings(
    '10000000-0000-0000-0000-000000000010',
    '00000000-0000-0000-0000-000000000001',
    'Updated group', 'Updated description', true, true
  );
  RESET ROLE;

  IF result->'conversation'->>'name' <> 'Updated group'
     OR result->'conversation'->>'description' <> 'Updated description' THEN
    RAISE EXCEPTION 'group settings RPC did not return updated values';
  END IF;

  BEGIN
    PERFORM public.agore_update_group_settings(
      '10000000-0000-0000-0000-000000000010',
      '00000000-0000-0000-0000-000000000002',
      'Unauthorized', NULL, true, false
    );
    RAISE EXCEPTION 'non-admin updated group settings';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_update_group_settings(
      '10000000-0000-0000-0000-000000000010',
      '00000000-0000-0000-0000-000000000003',
      'Former admin', NULL, true, false
    );
    RAISE EXCEPTION 'former admin updated group settings';
  EXCEPTION WHEN SQLSTATE '42501' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_update_group_settings(
      '10000000-0000-0000-0000-000000000011',
      '00000000-0000-0000-0000-000000000001',
      'Direct rename', NULL, true, false
    );
    RAISE EXCEPTION 'direct conversation was accepted as a group';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_update_group_settings(
      '10000000-0000-0000-0000-000000000099',
      '00000000-0000-0000-0000-000000000001',
      'Missing', NULL, true, false
    );
    RAISE EXCEPTION 'missing conversation was accepted';
  EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_update_group_settings(
      '10000000-0000-0000-0000-000000000010',
      '00000000-0000-0000-0000-000000000001',
      ' ', NULL, true, false
    );
    RAISE EXCEPTION 'blank group name was accepted';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;

  PERFORM public.agore_update_group_settings(
    '10000000-0000-0000-0000-000000000010',
    '00000000-0000-0000-0000-000000000001',
    NULL, '   ', false, true
  );

  SELECT name, description INTO saved_name, saved_description
  FROM public.conversations
  WHERE id = '10000000-0000-0000-0000-000000000010';

  IF saved_name <> 'Updated group' OR saved_description IS NOT NULL THEN
    RAISE EXCEPTION 'optional group field semantics were not preserved';
  END IF;
END;
$group_settings$;

DO $group_settings_privileges$
BEGIN
  IF has_function_privilege('anon', 'public.agore_update_group_settings(uuid,uuid,text,text,boolean,boolean)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.agore_update_group_settings(uuid,uuid,text,text,boolean,boolean)', 'EXECUTE') THEN
    RAISE EXCEPTION 'untrusted role can execute group settings RPC';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.agore_update_group_settings(uuid,uuid,text,text,boolean,boolean)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role cannot execute group settings RPC';
  END IF;
END;
$group_settings_privileges$;

\echo 'Atomic group settings regression tests passed'


-- Group additions must recheck blocks inside the database transaction.
UPDATE public.profiles
SET account_status = 'active'
WHERE id = '00000000-0000-0000-0000-000000000004';

DO $blocked_group_add$
DECLARE
  group_id uuid;
BEGIN
  SELECT id INTO group_id
  FROM public.conversations
  WHERE type = 'group' AND name = 'Atomic group';

  IF group_id IS NULL THEN
    RAISE EXCEPTION 'atomic group fixture was not created';
  END IF;

  SET LOCAL ROLE service_role;
  BEGIN
    PERFORM public.agore_add_group_member(
      group_id,
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000004'
    );
    RAISE EXCEPTION 'blocked group participant was added';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    IF SQLERRM NOT LIKE '%AGORE_GROUP_BLOCKED_MEMBER%' THEN RAISE; END IF;
  END;
  RESET ROLE;

  IF EXISTS (
    SELECT 1 FROM public.conversation_members
    WHERE conversation_id = group_id
      AND user_id = '00000000-0000-0000-0000-000000000004'
      AND left_at IS NULL
  ) THEN
    RAISE EXCEPTION 'blocked user received a group membership';
  END IF;
END;
$blocked_group_add$;

\echo 'Atomic group-add block regression test passed'

DO $group_add_privileges$
BEGIN
  IF has_function_privilege('anon', 'public.agore_add_group_member(uuid,uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.agore_add_group_member(uuid,uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'untrusted role can execute group member addition RPC';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.agore_add_group_member(uuid,uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role cannot execute group member addition RPC';
  END IF;
END;
$group_add_privileges$;
