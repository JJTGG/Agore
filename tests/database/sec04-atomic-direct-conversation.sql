\set ON_ERROR_STOP on

CREATE SCHEMA IF NOT EXISTS private;

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END;
$roles$;

DROP TABLE IF EXISTS public.conversation_members CASCADE;
DROP TABLE IF EXISTS public.conversations CASCADE;
DROP TABLE IF EXISTS public.follows CASCADE;
DROP TABLE IF EXISTS public.user_settings CASCADE;
DROP TABLE IF EXISTS public.blocks CASCADE;
DROP TABLE IF EXISTS public.profiles CASCADE;

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  display_name text NOT NULL,
  username text NOT NULL,
  avatar_path text,
  account_status text NOT NULL DEFAULT 'active'
);
CREATE TABLE public.blocks (
  blocker_id uuid NOT NULL REFERENCES public.profiles(id),
  blocked_id uuid NOT NULL REFERENCES public.profiles(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (blocker_id, blocked_id)
);
CREATE TABLE public.user_settings (
  user_id uuid PRIMARY KEY REFERENCES public.profiles(id),
  allow_messages_from text NOT NULL DEFAULT 'everyone'
);
CREATE TABLE public.follows (
  follower_id uuid NOT NULL REFERENCES public.profiles(id),
  following_id uuid NOT NULL REFERENCES public.profiles(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (follower_id, following_id)
);
CREATE TABLE public.conversations (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  type text NOT NULL,
  created_by uuid NOT NULL REFERENCES public.profiles(id),
  direct_participant_a uuid,
  direct_participant_b uuid,
  name text,
  description text,
  image_path text,
  last_message_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (type, direct_participant_a, direct_participant_b)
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

INSERT INTO public.profiles (id, display_name, username) VALUES
  ('00000000-0000-0000-0000-000000000001', 'Actor', 'actor'),
  ('00000000-0000-0000-0000-000000000002', 'Target', 'target'),
  ('00000000-0000-0000-0000-000000000003', 'Follower Only', 'followeronly'),
  ('00000000-0000-0000-0000-000000000004', 'Blocked', 'blocked'),
  ('00000000-0000-0000-0000-000000000005', 'Disabled', 'disabled');

INSERT INTO public.user_settings (user_id, allow_messages_from)
VALUES ('00000000-0000-0000-0000-000000000003', 'followers');

INSERT INTO public.follows (follower_id, following_id)
VALUES ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000003');

INSERT INTO public.blocks (blocker_id, blocked_id)
VALUES ('00000000-0000-0000-0000-000000000001', '00000000-0000-0000-0000-000000000004');

UPDATE public.profiles SET account_status = 'disabled'
WHERE id = '00000000-0000-0000-0000-000000000005';

\ir ../../supabase/migrations/20261214150000_create_direct_conversations_atomically.sql
\ir ../../supabase/migrations/20261214160000_atomic_follow_block_mutations.sql

DO $checks$
DECLARE
  result jsonb;
  direct_id uuid;
BEGIN
  SET LOCAL ROLE service_role;
  result := public.agore_create_direct_conversation(
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002'
  );
  RESET ROLE;

  direct_id := (result->'conversation'->>'id')::uuid;
  IF result->>'created' <> 'true' THEN RAISE EXCEPTION 'new direct conversation not marked created'; END IF;
  IF (SELECT count(*) FROM public.conversation_members WHERE conversation_id = direct_id) <> 2 THEN
    RAISE EXCEPTION 'direct conversation did not create both memberships';
  END IF;

  SET LOCAL ROLE service_role;
  result := public.agore_create_direct_conversation(
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002'
  );
  RESET ROLE;
  IF result->>'created' <> 'false' OR (result->'conversation'->>'id')::uuid <> direct_id THEN
    RAISE EXCEPTION 'existing direct conversation was not returned idempotently';
  END IF;

  BEGIN
    PERFORM public.agore_create_direct_conversation(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000001'
    );
    RAISE EXCEPTION 'self-conversation was accepted';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_create_direct_conversation(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000005'
    );
    RAISE EXCEPTION 'disabled target profile was accepted';
  EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_create_direct_conversation(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000004'
    );
    RAISE EXCEPTION 'blocked target was accepted';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    IF SQLERRM NOT LIKE '%AGORE_DM_BLOCKED%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.agore_create_direct_conversation(
      '00000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000003'
    );
    RAISE EXCEPTION 'non-follower was allowed to message follower-only target';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    IF SQLERRM NOT LIKE '%AGORE_DM_FOLLOWER_ONLY%' THEN RAISE; END IF;
  END;

  IF (SELECT count(*) FROM public.conversations) <> 1 THEN
    RAISE EXCEPTION 'rejected direct conversation attempts left partial rows';
  END IF;
END;
$checks$;

DO $privileges$
BEGIN
  IF has_function_privilege('anon', 'public.agore_create_direct_conversation(uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.agore_create_direct_conversation(uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'untrusted role can execute direct conversation RPC';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.agore_create_direct_conversation(uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role cannot execute direct conversation RPC';
  END IF;
END;
$privileges$;

\echo 'SEC-04 atomic direct conversation tests passed'


DO $relationship_mutations$
DECLARE
  result jsonb;
BEGIN
  SET LOCAL ROLE service_role;
  result := public.agore_create_follow(
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002'
  );
  RESET ROLE;

  IF result->>'changed' <> 'true' THEN
    RAISE EXCEPTION 'new follow was not marked changed';
  END IF;

  SET LOCAL ROLE service_role;
  result := public.agore_create_follow(
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002'
  );
  RESET ROLE;

  IF result->>'changed' <> 'false' THEN
    RAISE EXCEPTION 'duplicate follow was not idempotent';
  END IF;

  SET LOCAL ROLE service_role;
  result := public.agore_create_follow(
    '00000000-0000-0000-0000-000000000002',
    '00000000-0000-0000-0000-000000000001'
  );
  RESET ROLE;

  IF result->>'changed' <> 'true' THEN
    RAISE EXCEPTION 'reverse follow was not created';
  END IF;

  SET LOCAL ROLE service_role;
  result := public.agore_block_user(
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002'
  );
  RESET ROLE;

  IF result->>'blocked' <> 'true' OR result->>'changed' <> 'true' THEN
    RAISE EXCEPTION 'block operation did not report a new block';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.follows
    WHERE (follower_id = '00000000-0000-0000-0000-000000000001'
       AND following_id = '00000000-0000-0000-0000-000000000002')
       OR (follower_id = '00000000-0000-0000-0000-000000000002'
       AND following_id = '00000000-0000-0000-0000-000000000001')
  ) THEN
    RAISE EXCEPTION 'block operation did not remove both follow directions';
  END IF;

  SET LOCAL ROLE service_role;
  result := public.agore_block_user(
    '00000000-0000-0000-0000-000000000001',
    '00000000-0000-0000-0000-000000000002'
  );
  RESET ROLE;

  IF result->>'changed' <> 'false' THEN
    RAISE EXCEPTION 'repeated block was not idempotent';
  END IF;

  BEGIN
    PERFORM public.agore_create_follow(
      '00000000-0000-0000-0000-000000000002',
      '00000000-0000-0000-0000-000000000001'
    );
    RAISE EXCEPTION 'follow was accepted after a block';
  EXCEPTION WHEN SQLSTATE '42501' THEN
    IF SQLERRM NOT LIKE '%AGORE_RELATIONSHIP_BLOCKED%' THEN RAISE; END IF;
  END;

  BEGIN
    PERFORM public.agore_create_follow(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000005'
    );
    RAISE EXCEPTION 'follow to disabled profile was accepted';
  EXCEPTION WHEN SQLSTATE 'P0002' THEN NULL;
  END;

  BEGIN
    PERFORM public.agore_block_user(
      '00000000-0000-0000-0000-000000000001',
      '00000000-0000-0000-0000-000000000001'
    );
    RAISE EXCEPTION 'self-block was accepted';
  EXCEPTION WHEN SQLSTATE '22023' THEN NULL;
  END;
END;
$relationship_mutations$;

DO $relationship_privileges$
BEGIN
  IF has_function_privilege('anon', 'public.agore_create_follow(uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.agore_create_follow(uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.agore_block_user(uuid,uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.agore_block_user(uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'untrusted role can execute relationship mutation RPCs';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.agore_create_follow(uuid,uuid)', 'EXECUTE')
     OR NOT has_function_privilege('service_role', 'public.agore_block_user(uuid,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'service_role cannot execute relationship mutation RPCs';
  END IF;
END;
$relationship_privileges$;

\echo 'Atomic follow/block regression tests passed'
