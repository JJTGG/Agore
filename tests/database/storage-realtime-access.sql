\set ON_ERROR_STOP on

-- Disposable PostgreSQL fixture for the repository's real Storage and Realtime
-- policy migrations. Invoked after sec01-sec02-profile-membership-privileges.sql.

CREATE SCHEMA IF NOT EXISTS storage;
CREATE SCHEMA IF NOT EXISTS realtime;
CREATE SCHEMA IF NOT EXISTS private;

CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$$;
CREATE OR REPLACE FUNCTION realtime.topic()
RETURNS text LANGUAGE sql STABLE AS $$
  SELECT NULLIF(current_setting('realtime.topic', true), '')
$$;
CREATE OR REPLACE FUNCTION storage.allow_any_operation(text[])
RETURNS boolean LANGUAGE sql STABLE AS $$ SELECT true $$;
CREATE OR REPLACE FUNCTION storage.foldername(object_name text)
RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
  SELECT (string_to_array(object_name, '/'))[1:array_length(string_to_array(object_name, '/'), 1) - 1]
$$;

DROP TABLE IF EXISTS storage.objects CASCADE;
DROP TABLE IF EXISTS realtime.messages CASCADE;
DROP TABLE IF EXISTS public.messages CASCADE;
DROP TABLE IF EXISTS private.agore_test_blocked_conversations CASCADE;

CREATE TABLE storage.objects (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  bucket_id text NOT NULL,
  name text NOT NULL,
  metadata jsonb NOT NULL DEFAULT '{}'::jsonb
);
CREATE TABLE realtime.messages (
  id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  extension text NOT NULL
);
CREATE TABLE public.messages (
  id uuid PRIMARY KEY,
  conversation_id uuid NOT NULL REFERENCES public.conversations(id),
  deleted_at timestamptz
);
CREATE TABLE private.agore_test_blocked_conversations (
  conversation_id uuid NOT NULL,
  user_id uuid NOT NULL,
  PRIMARY KEY (conversation_id, user_id)
);

CREATE OR REPLACE FUNCTION private.agore_direct_conversation_blocked(
  target_conversation_id uuid, target_user_id uuid
)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog, private
AS $$
  SELECT EXISTS (
    SELECT 1 FROM private.agore_test_blocked_conversations
    WHERE conversation_id = target_conversation_id
      AND user_id = target_user_id
  )
$$;

GRANT USAGE ON SCHEMA public, private, storage, realtime, auth TO authenticated;
GRANT EXECUTE ON FUNCTION auth.uid(), realtime.topic(),
  storage.allow_any_operation(text[]), storage.foldername(text),
  private.agore_direct_conversation_blocked(uuid, uuid) TO authenticated;
GRANT SELECT ON public.messages, public.conversation_members TO authenticated;
GRANT SELECT, INSERT ON storage.objects, realtime.messages TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA realtime TO authenticated;

ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
ALTER TABLE realtime.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;

CREATE POLICY storage_fixture_messages_read
ON public.messages FOR SELECT TO authenticated USING (true);
CREATE POLICY storage_fixture_members_read
ON public.conversation_members FOR SELECT TO authenticated USING (true);
CREATE POLICY agore_message_media_select_member
ON storage.objects FOR SELECT TO authenticated
USING (bucket_id = 'message-media');

-- Apply the actual policies from the repository, not copies of their predicates.
\ir ../../supabase/migrations/20261010112147_allow_authenticated_avatar_signing.sql
\ir ../../supabase/migrations/20261007213836_authorize_agore_typing_broadcast.sql
\ir ../../supabase/migrations/20261007220751_authorize_agore_conversation_presence.sql
\ir ../../supabase/migrations/20261213114023_allow_message_media_bulk_signing.sql

INSERT INTO public.profiles (id, username, display_name)
VALUES ('00000000-0000-0000-0000-000000000003', 'outsider', 'Outsider')
ON CONFLICT (id) DO NOTHING;

INSERT INTO public.conversations (id, type)
VALUES ('10000000-0000-0000-0000-000000000005', 'group');

INSERT INTO public.conversation_members (conversation_id, user_id, role)
VALUES
 ('10000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000001', 'admin'),
 ('10000000-0000-0000-0000-000000000005', '00000000-0000-0000-0000-000000000002', 'admin');

INSERT INTO public.messages (id, conversation_id, deleted_at) VALUES
 ('20000000-0000-0000-0000-000000000001', '10000000-0000-0000-0000-000000000005', NULL),
 ('20000000-0000-0000-0000-000000000002', '10000000-0000-0000-0000-000000000003', NULL),
 ('20000000-0000-0000-0000-000000000003', '10000000-0000-0000-0000-000000000005', now());

INSERT INTO storage.objects (bucket_id, name) VALUES
 ('avatars', '00000000-0000-0000-0000-000000000001/avatar.png'),
 ('avatars', '00000000-0000-0000-0000-000000000002/avatar.png'),
 ('message-media', '20000000-0000-0000-0000-000000000001/group-file.pdf'),
 ('message-media', '20000000-0000-0000-0000-000000000002/direct-file.pdf'),
 ('message-media', '20000000-0000-0000-0000-000000000003/deleted-file.pdf'),
 ('post-media', 'public-post/post.png');

INSERT INTO realtime.messages (extension) VALUES ('broadcast'), ('presence');

-- Authenticated avatar signing is allowed; unrelated buckets remain private.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
SET ROLE authenticated;
DO $avatar$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM storage.objects WHERE bucket_id = 'avatars';
 IF n <> 2 THEN RAISE EXCEPTION 'expected 2 visible avatar objects; found %', n; END IF;
 SELECT count(*) INTO n FROM storage.objects WHERE bucket_id = 'post-media';
 IF n <> 0 THEN RAISE EXCEPTION 'avatar policy exposed post-media objects'; END IF;
 SELECT count(*) INTO n FROM storage.objects WHERE bucket_id = 'message-media';
 IF n <> 2 THEN RAISE EXCEPTION 'active member should see 2 live message-media objects; found %', n; END IF;
END
$avatar$;
RESET ROLE;

-- A non-member cannot sign message media.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', false);
SET ROLE authenticated;
DO $nonmember_storage$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM storage.objects WHERE bucket_id = 'message-media';
 IF n <> 0 THEN RAISE EXCEPTION 'non-member accessed message-media objects'; END IF;
END
$nonmember_storage$;
RESET ROLE;

-- Leaving a group revokes both Storage and Realtime access.
UPDATE public.conversation_members SET left_at = now()
WHERE conversation_id = '10000000-0000-0000-0000-000000000005'
  AND user_id = '00000000-0000-0000-0000-000000000002';
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000002', false);
SELECT set_config('realtime.topic', 'conversation:10000000-0000-0000-0000-000000000005:typing', false);
SET ROLE authenticated;
DO $former_member$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM storage.objects WHERE bucket_id = 'message-media';
 IF n <> 0 THEN RAISE EXCEPTION 'former member accessed message-media objects'; END IF;
 SELECT count(*) INTO n FROM realtime.messages WHERE extension = 'broadcast';
 IF n <> 0 THEN RAISE EXCEPTION 'former member received typing broadcasts'; END IF;
END
$former_member$;
RESET ROLE;
UPDATE public.conversation_members SET left_at = NULL
WHERE conversation_id = '10000000-0000-0000-0000-000000000005'
  AND user_id = '00000000-0000-0000-0000-000000000002';

-- Active members receive both typing broadcasts and presence events.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
SELECT set_config('realtime.topic', 'conversation:10000000-0000-0000-0000-000000000005:typing', false);
SET ROLE authenticated;
DO $typing_receive$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM realtime.messages WHERE extension = 'broadcast';
 IF n <> 1 THEN RAISE EXCEPTION 'active member should receive typing broadcast; found %', n; END IF;
END
$typing_receive$;
INSERT INTO realtime.messages (extension) VALUES ('broadcast');
RESET ROLE;

SELECT set_config('realtime.topic', 'conversation:10000000-0000-0000-0000-000000000005:presence', false);
SET ROLE authenticated;
DO $presence_receive$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM realtime.messages WHERE extension = 'presence';
 IF n <> 1 THEN RAISE EXCEPTION 'active member should receive presence; found %', n; END IF;
END
$presence_receive$;
INSERT INTO realtime.messages (extension) VALUES ('presence');
RESET ROLE;

-- A non-member cannot receive or send on another conversation's topic.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', false);
SELECT set_config('realtime.topic', 'conversation:10000000-0000-0000-0000-000000000005:typing', false);
SET ROLE authenticated;
DO $nonmember_realtime$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM realtime.messages WHERE extension = 'broadcast';
 IF n <> 0 THEN RAISE EXCEPTION 'non-member received typing broadcast'; END IF;
 BEGIN
  INSERT INTO realtime.messages (extension) VALUES ('broadcast');
  RAISE EXCEPTION 'non-member sent typing broadcast';
 EXCEPTION WHEN insufficient_privilege THEN NULL;
 END;
END
$nonmember_realtime$;
RESET ROLE;

-- Deleted-message media and media from a blocked direct conversation stay hidden.
INSERT INTO private.agore_test_blocked_conversations
VALUES ('10000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000001');
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
SET ROLE authenticated;
DO $blocked_media$
DECLARE n integer;
BEGIN
 SELECT count(*) INTO n FROM storage.objects WHERE bucket_id = 'message-media';
 IF n <> 1 THEN RAISE EXCEPTION 'expected only group media after blocked/deleted filtering; found %', n; END IF;
END
$blocked_media$;
RESET ROLE;

\echo 'Storage and Realtime authorization regression tests passed'
