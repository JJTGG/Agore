\set ON_ERROR_STOP on

-- Disposable PostgreSQL fixture. The baseline policies below model an
-- existing permissive ownership decision; they are not a reconstruction of
-- the full production messaging/storage schema. SEC-06 tests composition
-- with the actual pending migration, not the historical membership rules.
CREATE SCHEMA IF NOT EXISTS storage;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS auth;

DROP TABLE IF EXISTS storage.objects CASCADE;
DROP TABLE IF EXISTS public.messages CASCADE;
DROP TABLE IF EXISTS public.message_media CASCADE;
DROP TABLE IF EXISTS public.message_reactions CASCADE;
DROP TABLE IF EXISTS public.comment_media CASCADE;
DROP TABLE IF EXISTS public.profiles CASCADE;
DROP FUNCTION IF EXISTS private.agore_current_user_is_active();

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  account_status text NOT NULL CHECK (account_status IN ('active', 'disabled', 'deleted'))
);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA public, auth, private, storage TO authenticated;
GRANT SELECT ON public.profiles TO authenticated;
CREATE POLICY sec06_profile_owner ON public.profiles FOR SELECT TO authenticated
USING (id = (SELECT auth.uid()));

-- Create the five prerequisite tables for the actual SEC-05 migration.
CREATE TABLE public.posts (id uuid PRIMARY KEY, author_id uuid NOT NULL);
CREATE TABLE public.comments (id uuid PRIMARY KEY, author_id uuid NOT NULL);
CREATE TABLE public.post_media (post_id uuid NOT NULL);
CREATE TABLE public.post_reactions (user_id uuid NOT NULL);
CREATE TABLE public.reposts (user_id uuid NOT NULL);
\ir ../../supabase/migrations/20261217192700_enforce_active_social_write_policies.sql

-- These small synthetic tables deliberately isolate policy composition
-- from the independent message-membership and media-path predicates.
CREATE TABLE public.messages (id integer PRIMARY KEY, owner_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.messages TO authenticated;
CREATE POLICY sec06_messages_read ON public.messages FOR SELECT TO authenticated USING (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_messages_insert ON public.messages FOR INSERT TO authenticated WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_messages_update ON public.messages FOR UPDATE TO authenticated
USING (owner_id = (SELECT auth.uid())) WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_messages_delete ON public.messages FOR DELETE TO authenticated USING (owner_id = (SELECT auth.uid()));

CREATE TABLE public.message_media (id integer PRIMARY KEY, owner_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.message_media ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_media TO authenticated;
CREATE POLICY sec06_message_media_read ON public.message_media FOR SELECT TO authenticated USING (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_message_media_insert ON public.message_media FOR INSERT TO authenticated WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_message_media_update ON public.message_media FOR UPDATE TO authenticated
USING (owner_id = (SELECT auth.uid())) WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_message_media_delete ON public.message_media FOR DELETE TO authenticated USING (owner_id = (SELECT auth.uid()));

CREATE TABLE public.message_reactions (id integer PRIMARY KEY, owner_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.message_reactions ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.message_reactions TO authenticated;
CREATE POLICY sec06_message_reactions_read ON public.message_reactions FOR SELECT TO authenticated USING (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_message_reactions_insert ON public.message_reactions FOR INSERT TO authenticated WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_message_reactions_update ON public.message_reactions FOR UPDATE TO authenticated
USING (owner_id = (SELECT auth.uid())) WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_message_reactions_delete ON public.message_reactions FOR DELETE TO authenticated USING (owner_id = (SELECT auth.uid()));

CREATE TABLE public.comment_media (id integer PRIMARY KEY, owner_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.comment_media ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.comment_media TO authenticated;
CREATE POLICY sec06_comment_media_read ON public.comment_media FOR SELECT TO authenticated USING (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_comment_media_insert ON public.comment_media FOR INSERT TO authenticated WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_comment_media_delete ON public.comment_media FOR DELETE TO authenticated USING (owner_id = (SELECT auth.uid()));

CREATE TABLE storage.objects (
  id integer PRIMARY KEY,
  bucket_id text NOT NULL,
  owner_id uuid NOT NULL,
  payload text NOT NULL
);
ALTER TABLE storage.objects ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON storage.objects TO authenticated;
CREATE POLICY sec06_storage_read ON storage.objects FOR SELECT TO authenticated USING (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_storage_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_storage_update ON storage.objects FOR UPDATE TO authenticated
USING (owner_id = (SELECT auth.uid())) WITH CHECK (owner_id = (SELECT auth.uid()));
CREATE POLICY sec06_storage_delete ON storage.objects FOR DELETE TO authenticated USING (owner_id = (SELECT auth.uid()));

\ir ../../supabase/migrations/20261218054917_enforce_active_messaging_and_storage_writes.sql

INSERT INTO public.profiles VALUES
 ('00000000-0000-0000-0000-000000000001', 'active'),
 ('00000000-0000-0000-0000-000000000002', 'active');

-- A live authenticated actor can perform allowed writes but cannot acquire
-- ownership of another actor's rows or an absent UPDATE permission.
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
SET ROLE authenticated;
DO $active$
DECLARE target text; bucket text; i integer := 0; n integer;
BEGIN
  FOREACH target IN ARRAY ARRAY['messages','message_media','message_reactions','comment_media'] LOOP
    EXECUTE format('INSERT INTO public.%I VALUES (1, auth.uid(), %L), (2, auth.uid(), %L)', target, 'original', 'delete me');
    EXECUTE format('UPDATE public.%I SET payload = %L WHERE id=1', target, 'updated');
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> (CASE WHEN target = 'comment_media' THEN 0 ELSE 1 END) THEN
      RAISE EXCEPTION 'unexpected active UPDATE result for %: %', target, n;
    END IF;
    EXECUTE format('DELETE FROM public.%I WHERE id=2', target);
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'active DELETE denied for %', target; END IF;
    BEGIN
      EXECUTE format('INSERT INTO public.%I VALUES (3, %L::uuid, %L)', target, '00000000-0000-0000-0000-000000000002', 'foreign');
      RAISE EXCEPTION 'active actor inserted foreign row in %', target;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;
  FOREACH bucket IN ARRAY ARRAY['avatars','post-media','message-media','group-media','comment-media'] LOOP
    i := i + 1;
    INSERT INTO storage.objects VALUES (i, bucket, auth.uid(), 'original'), (i+10, bucket, auth.uid(), 'delete me');
    INSERT INTO storage.objects VALUES (i, bucket, auth.uid(), 'upserted')
      ON CONFLICT (id) DO UPDATE SET payload = EXCLUDED.payload;
    DELETE FROM storage.objects WHERE id=i+10;
    GET DIAGNOSTICS n = ROW_COUNT;
    IF n <> 1 THEN RAISE EXCEPTION 'active DELETE denied for bucket %', bucket; END IF;
  END LOOP;
  INSERT INTO storage.objects VALUES (99, 'unrelated-bucket', auth.uid(), 'unrelated');
END
$active$;
RESET ROLE;

-- Disable the actor without changing the JWT subject or issuing a new token.
UPDATE public.profiles SET account_status='disabled' WHERE id='00000000-0000-0000-0000-000000000001';

-- Run every denied operation for disabled, deleted, and missing profile.
DO $states$
DECLARE target text; bucket text; state text; i integer; n integer;
BEGIN
  FOREACH state IN ARRAY ARRAY['disabled', 'deleted', 'missing'] LOOP
    IF state = 'missing' THEN
      DELETE FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000001';
    ELSE
      UPDATE public.profiles SET account_status=state WHERE id='00000000-0000-0000-0000-000000000001';
    END IF;
    SET LOCAL ROLE authenticated;
    FOREACH target IN ARRAY ARRAY['messages','message_media','message_reactions','comment_media'] LOOP
      -- Existing SELECT visibility must not be changed by this batch.
      EXECUTE format('SELECT count(*) FROM public.%I WHERE id=1', target) INTO n;
      IF n <> 1 THEN RAISE EXCEPTION 'read policy changed for % / %', target,state; END IF;
      BEGIN
        EXECUTE format('INSERT INTO public.%I VALUES (3, auth.uid(), %L)', target, 'denied');
        RAISE EXCEPTION 'inactive INSERT allowed: % / %', target,state;
      EXCEPTION WHEN insufficient_privilege THEN NULL;
      END;
      EXECUTE format('UPDATE public.%I SET payload=%L WHERE id=1', target, 'denied');
      GET DIAGNOSTICS n=ROW_COUNT;
      IF n<>0 THEN RAISE EXCEPTION 'inactive UPDATE allowed: % / %', target,state; END IF;
      EXECUTE format('DELETE FROM public.%I WHERE id=1', target);
      GET DIAGNOSTICS n=ROW_COUNT;
      IF n<>0 THEN RAISE EXCEPTION 'inactive DELETE allowed: % / %', target,state; END IF;
    END LOOP;
    i:=0;
    FOREACH bucket IN ARRAY ARRAY['avatars','post-media','message-media','group-media','comment-media'] LOOP
      i:=i+1;
      SELECT count(*) INTO n FROM storage.objects WHERE id=i;
      IF n<>1 THEN RAISE EXCEPTION 'Storage read policy changed: % / %',bucket,state; END IF;
      BEGIN
        INSERT INTO storage.objects VALUES (i+20,bucket,auth.uid(),'denied');
        RAISE EXCEPTION 'inactive Storage INSERT allowed: % / %',bucket,state;
      EXCEPTION WHEN insufficient_privilege THEN NULL;
      END;
      BEGIN
        INSERT INTO storage.objects VALUES (i,bucket,auth.uid(),'denied')
          ON CONFLICT (id) DO UPDATE SET payload=EXCLUDED.payload;
        RAISE EXCEPTION 'inactive Storage upsert allowed: % / %',bucket,state;
      EXCEPTION WHEN insufficient_privilege THEN NULL;
      END;
      UPDATE storage.objects SET payload='denied' WHERE id=i;
      GET DIAGNOSTICS n=ROW_COUNT;
      IF n<>0 THEN RAISE EXCEPTION 'inactive Storage UPDATE allowed: % / %',bucket,state; END IF;
      DELETE FROM storage.objects WHERE id=i;
      GET DIAGNOSTICS n=ROW_COUNT;
      IF n<>0 THEN RAISE EXCEPTION 'inactive Storage DELETE allowed: % / %',bucket,state; END IF;
    END LOOP;
    BEGIN
      UPDATE storage.objects SET bucket_id='avatars' WHERE id=99;
      RAISE EXCEPTION 'inactive relocation into guarded bucket allowed: %',state;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
    UPDATE storage.objects SET bucket_id='unrelated-bucket' WHERE id=1;
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>0 THEN RAISE EXCEPTION 'inactive relocation out of guarded bucket allowed: %',state; END IF;
    UPDATE storage.objects SET payload='still allowed' WHERE id=99;
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>1 THEN RAISE EXCEPTION 'unrelated bucket policy changed: %',state; END IF;
    RESET ROLE;
  END LOOP;
END
$states$;

-- Restoring active status must restore the existing policy permissions.
INSERT INTO public.profiles VALUES ('00000000-0000-0000-0000-000000000001','active');
SET ROLE authenticated;
DO $restored$
DECLARE n integer;
BEGIN
  UPDATE public.messages SET payload='restored' WHERE id=1;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'reactivated message write denied'; END IF;
  UPDATE storage.objects SET payload='restored' WHERE id=1;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'reactivated Storage write denied'; END IF;
END
$restored$;
RESET ROLE;

DROP TABLE storage.objects;
DROP TABLE public.messages;
DROP TABLE public.message_media;
DROP TABLE public.message_reactions;
DROP TABLE public.comment_media;
DROP TABLE public.reposts, public.post_reactions, public.post_media, public.comments, public.posts, public.profiles CASCADE;
DROP FUNCTION private.agore_current_user_is_active();

\echo 'SEC-06 active messaging and storage write policy tests passed'
