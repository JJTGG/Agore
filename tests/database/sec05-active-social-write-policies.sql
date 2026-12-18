\set ON_ERROR_STOP on

DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END;
$roles$;

CREATE SCHEMA IF NOT EXISTS auth;
CREATE OR REPLACE FUNCTION auth.uid()
RETURNS uuid LANGUAGE sql STABLE AS $function$
  SELECT NULLIF(current_setting('request.jwt.claim.sub', true), '')::uuid
$function$;
CREATE SCHEMA IF NOT EXISTS private;

-- SEC-05 owns an isolated minimal schema. SEC-03 runs after this fixture.
DROP TABLE IF EXISTS public.conversation_members CASCADE;
DROP TABLE IF EXISTS public.conversations CASCADE;
DROP TABLE IF EXISTS public.reposts CASCADE;
DROP TABLE IF EXISTS public.post_reactions CASCADE;
DROP TABLE IF EXISTS public.post_media CASCADE;
DROP TABLE IF EXISTS public.comments CASCADE;
DROP TABLE IF EXISTS public.posts CASCADE;
DROP TABLE IF EXISTS public.profiles CASCADE;
DROP FUNCTION IF EXISTS private.agore_current_user_is_active();

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  account_status text NOT NULL CHECK (account_status IN ('active', 'disabled', 'deleted'))
);
CREATE TABLE public.posts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  author_id uuid NOT NULL REFERENCES public.profiles(id),
  content text NOT NULL,
  updated_at timestamptz NOT NULL DEFAULT now(),
  deleted_at timestamptz
);
CREATE TABLE public.comments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL REFERENCES public.posts(id),
  author_id uuid NOT NULL REFERENCES public.profiles(id),
  parent_comment_id uuid REFERENCES public.comments(id),
  content text NOT NULL,
  deleted_at timestamptz
);
CREATE TABLE public.post_media (
  id uuid PRIMARY KEY,
  post_id uuid NOT NULL REFERENCES public.posts(id),
  storage_path text NOT NULL
);
CREATE TABLE public.post_reactions (
  post_id uuid NOT NULL REFERENCES public.posts(id),
  user_id uuid NOT NULL REFERENCES public.profiles(id),
  reaction_type text NOT NULL,
  PRIMARY KEY (post_id, user_id)
);
CREATE TABLE public.reposts (
  id uuid PRIMARY KEY,
  post_id uuid NOT NULL REFERENCES public.posts(id),
  user_id uuid NOT NULL REFERENCES public.profiles(id)
);

ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.posts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_media ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_reactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reposts ENABLE ROW LEVEL SECURITY;

GRANT USAGE ON SCHEMA public, auth, private TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth.uid() TO authenticated;
GRANT SELECT ON public.profiles TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE
  ON public.posts, public.comments, public.post_media, public.post_reactions, public.reposts
  TO authenticated;
GRANT ALL PRIVILEGES
  ON public.profiles, public.posts, public.comments, public.post_media, public.post_reactions, public.reposts
  TO service_role;

CREATE POLICY profiles_select_self_or_active ON public.profiles FOR SELECT TO authenticated
USING (id = (SELECT auth.uid()) OR account_status = 'active');

CREATE POLICY posts_select_own ON public.posts FOR SELECT TO authenticated
USING (author_id = (SELECT auth.uid()));
CREATE POLICY posts_insert_self ON public.posts FOR INSERT TO authenticated
WITH CHECK (author_id = (SELECT auth.uid()));
CREATE POLICY posts_update_self ON public.posts FOR UPDATE TO authenticated
USING (author_id = (SELECT auth.uid())) WITH CHECK (author_id = (SELECT auth.uid()));
CREATE POLICY posts_delete_self ON public.posts FOR DELETE TO authenticated
USING (author_id = (SELECT auth.uid()));

CREATE POLICY comments_select_own ON public.comments FOR SELECT TO authenticated
USING (author_id = (SELECT auth.uid()));
CREATE POLICY comments_insert_self ON public.comments FOR INSERT TO authenticated
WITH CHECK (author_id = (SELECT auth.uid()));
CREATE POLICY comments_update_self ON public.comments FOR UPDATE TO authenticated
USING (author_id = (SELECT auth.uid())) WITH CHECK (author_id = (SELECT auth.uid()));
CREATE POLICY comments_delete_self ON public.comments FOR DELETE TO authenticated
USING (author_id = (SELECT auth.uid()));

CREATE POLICY post_media_select_own ON public.post_media FOR SELECT TO authenticated
USING (EXISTS (SELECT 1 FROM public.posts AS post
               WHERE post.id = post_media.post_id AND post.author_id = (SELECT auth.uid())));
CREATE POLICY post_media_insert_own_post ON public.post_media FOR INSERT TO authenticated
WITH CHECK (EXISTS (SELECT 1 FROM public.posts AS post
                    WHERE post.id = post_media.post_id AND post.author_id = (SELECT auth.uid())));
CREATE POLICY post_media_update_own_post ON public.post_media FOR UPDATE TO authenticated
USING (EXISTS (SELECT 1 FROM public.posts AS post
               WHERE post.id = post_media.post_id AND post.author_id = (SELECT auth.uid())))
WITH CHECK (EXISTS (SELECT 1 FROM public.posts AS post
                    WHERE post.id = post_media.post_id AND post.author_id = (SELECT auth.uid())));
CREATE POLICY post_media_delete_own_post ON public.post_media FOR DELETE TO authenticated
USING (EXISTS (SELECT 1 FROM public.posts AS post
               WHERE post.id = post_media.post_id AND post.author_id = (SELECT auth.uid())));

CREATE POLICY post_reactions_select_own ON public.post_reactions FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));
CREATE POLICY post_reactions_insert_self ON public.post_reactions FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY post_reactions_update_self ON public.post_reactions FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid())) WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY post_reactions_delete_self ON public.post_reactions FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE POLICY reposts_select_own ON public.reposts FOR SELECT TO authenticated
USING (user_id = (SELECT auth.uid()));
CREATE POLICY reposts_insert_self ON public.reposts FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY reposts_delete_self ON public.reposts FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()));

\ir ../../supabase/migrations/20261217192700_enforce_active_social_write_policies.sql

INSERT INTO public.profiles (id, account_status) VALUES
  ('00000000-0000-0000-0000-000000000001', 'active'),
  ('00000000-0000-0000-0000-000000000003', 'disabled');

INSERT INTO public.posts (id, author_id, content)
VALUES ('20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000003', 'disabled post');
INSERT INTO public.comments (id, post_id, author_id, content)
VALUES ('30000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000003', 'disabled comment');
INSERT INTO public.post_media (id, post_id, storage_path)
VALUES ('40000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000003', 'disabled/post-media');
INSERT INTO public.post_reactions (post_id, user_id, reaction_type)
VALUES ('20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000003', 'like');
INSERT INTO public.reposts (id, post_id, user_id)
VALUES ('50000000-0000-0000-0000-000000000003', '20000000-0000-0000-0000-000000000003', '00000000-0000-0000-0000-000000000003');

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000003', false);
DO $disabled_writes$
DECLARE affected integer;
BEGIN
  BEGIN
    INSERT INTO public.posts (id, author_id, content)
    VALUES ('20000000-0000-0000-0000-000000000004', auth.uid(), 'blocked');
    RAISE EXCEPTION 'disabled user inserted a post';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  UPDATE public.posts SET content = 'blocked' WHERE id = '20000000-0000-0000-0000-000000000003';
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user updated a post'; END IF;
  DELETE FROM public.posts WHERE id = '20000000-0000-0000-0000-000000000003';
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user deleted a post'; END IF;

  BEGIN
    INSERT INTO public.comments (id, post_id, author_id, content)
    VALUES ('30000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000003', auth.uid(), 'blocked');
    RAISE EXCEPTION 'disabled user inserted a comment';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  UPDATE public.comments SET content = 'blocked' WHERE id = '30000000-0000-0000-0000-000000000003';
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user updated a comment'; END IF;
  DELETE FROM public.comments WHERE id = '30000000-0000-0000-0000-000000000003';
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user deleted a comment'; END IF;

  BEGIN
    INSERT INTO public.post_media (id, post_id, storage_path)
    VALUES ('40000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000003', 'blocked');
    RAISE EXCEPTION 'disabled user inserted post media';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  UPDATE public.post_media SET storage_path = 'blocked' WHERE id = '40000000-0000-0000-0000-000000000003';
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user updated post media'; END IF;
  DELETE FROM public.post_media WHERE id = '40000000-0000-0000-0000-000000000003';
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user deleted post media'; END IF;

  BEGIN
    INSERT INTO public.post_reactions (post_id, user_id, reaction_type)
    VALUES ('20000000-0000-0000-0000-000000000003', auth.uid(), 'love');
    RAISE EXCEPTION 'disabled user inserted a post reaction';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  UPDATE public.post_reactions SET reaction_type = 'love'
  WHERE post_id = '20000000-0000-0000-0000-000000000003' AND user_id = auth.uid();
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user updated a post reaction'; END IF;
  DELETE FROM public.post_reactions
  WHERE post_id = '20000000-0000-0000-0000-000000000003' AND user_id = auth.uid();
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user deleted a post reaction'; END IF;

  BEGIN
    INSERT INTO public.reposts (id, post_id, user_id)
    VALUES ('50000000-0000-0000-0000-000000000004', '20000000-0000-0000-0000-000000000003', auth.uid());
    RAISE EXCEPTION 'disabled user inserted a repost';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  DELETE FROM public.reposts WHERE id = '50000000-0000-0000-0000-000000000003';
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 0 THEN RAISE EXCEPTION 'disabled user deleted a repost'; END IF;
END;
$disabled_writes$;
RESET ROLE;

DO $disabled_rows_unchanged$
BEGIN
  IF (SELECT content FROM public.posts WHERE id = '20000000-0000-0000-0000-000000000003') <> 'disabled post'
     OR (SELECT content FROM public.comments WHERE id = '30000000-0000-0000-0000-000000000003') <> 'disabled comment'
     OR (SELECT storage_path FROM public.post_media WHERE id = '40000000-0000-0000-0000-000000000003') <> 'disabled/post-media'
     OR NOT EXISTS (SELECT 1 FROM public.post_reactions WHERE post_id = '20000000-0000-0000-0000-000000000003' AND user_id = '00000000-0000-0000-0000-000000000003')
     OR NOT EXISTS (SELECT 1 FROM public.reposts WHERE id = '50000000-0000-0000-0000-000000000003') THEN
    RAISE EXCEPTION 'disabled account modified existing social content';
  END IF;
END;
$disabled_rows_unchanged$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
INSERT INTO public.posts (id, author_id, content)
VALUES ('20000000-0000-0000-0000-000000000001', auth.uid(), 'active post');
INSERT INTO public.comments (id, post_id, author_id, content)
VALUES ('30000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', auth.uid(), 'active comment');
INSERT INTO public.post_media (id, post_id, storage_path)
VALUES ('40000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', 'active/post-media');
INSERT INTO public.post_reactions (post_id, user_id, reaction_type)
VALUES ('20000000-0000-0000-0000-000000000001', auth.uid(), 'like');
INSERT INTO public.reposts (id, post_id, user_id)
VALUES ('50000000-0000-0000-0000-000000000001', '20000000-0000-0000-0000-000000000001', auth.uid());
UPDATE public.posts SET content = 'active post updated'
WHERE id = '20000000-0000-0000-0000-000000000001';
RESET ROLE;

DO $active_writes$
BEGIN
  IF (SELECT content FROM public.posts WHERE id = '20000000-0000-0000-0000-000000000001') <> 'active post updated'
     OR NOT EXISTS (SELECT 1 FROM public.comments WHERE id = '30000000-0000-0000-0000-000000000001')
     OR NOT EXISTS (SELECT 1 FROM public.post_media WHERE id = '40000000-0000-0000-0000-000000000001')
     OR NOT EXISTS (SELECT 1 FROM public.post_reactions WHERE post_id = '20000000-0000-0000-0000-000000000001' AND user_id = '00000000-0000-0000-0000-000000000001')
     OR NOT EXISTS (SELECT 1 FROM public.reposts WHERE id = '50000000-0000-0000-0000-000000000001') THEN
    RAISE EXCEPTION 'active account lost expected social write access';
  END IF;
END;
$active_writes$;

-- The next migration closes direct hard-delete and deletion-marker bypasses
-- while preserving the current API's creation and edit payloads.
GRANT INSERT (deleted_at), UPDATE (deleted_at) ON public.comments TO PUBLIC;
GRANT INSERT (deleted_at), UPDATE (deleted_at) ON public.posts TO authenticated;
GRANT DELETE ON public.comments, public.posts TO anon;
\ir ../../supabase/migrations/20261218153521_protect_server_owned_content_deletion.sql

DO $content_privileges$
DECLARE
  role_name text;
  table_name text;
BEGIN
  FOREACH role_name IN ARRAY ARRAY['anon', 'authenticated'] LOOP
    FOREACH table_name IN ARRAY ARRAY['public.posts', 'public.comments'] LOOP
      IF has_table_privilege(role_name, table_name, 'DELETE')
         OR has_column_privilege(role_name, table_name, 'deleted_at', 'INSERT')
         OR has_column_privilege(role_name, table_name, 'deleted_at', 'UPDATE') THEN
        RAISE EXCEPTION '% retains a content-deletion bypass on %', role_name, table_name;
      END IF;
    END LOOP;
  END LOOP;
  IF NOT has_column_privilege('authenticated', 'public.posts', 'content', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.comments', 'content', 'UPDATE')
     OR NOT has_column_privilege('authenticated', 'public.comments', 'parent_comment_id', 'INSERT')
     OR NOT has_column_privilege('service_role', 'public.comments', 'deleted_at', 'UPDATE')
     OR NOT has_column_privilege('service_role', 'public.posts', 'deleted_at', 'UPDATE') THEN
    RAISE EXCEPTION 'required user edit or server deletion privilege missing';
  END IF;
END;
$content_privileges$;

SET ROLE authenticated;
SELECT set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-000000000001', false);
DO $content_api_writes$
DECLARE
  created_post uuid;
  created_comment uuid;
  affected integer;
BEGIN
  INSERT INTO public.posts (author_id, content)
  VALUES (auth.uid(), 'created via allowed payload') RETURNING id INTO created_post;
  INSERT INTO public.comments (post_id, author_id, parent_comment_id, content)
  VALUES (created_post, auth.uid(), NULL, 'created comment') RETURNING id INTO created_comment;
  UPDATE public.posts SET content = 'edited post', updated_at = now() WHERE id = created_post;
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 1 THEN RAISE EXCEPTION 'active post edit no longer works'; END IF;
  UPDATE public.comments SET content = 'edited comment' WHERE id = created_comment;
  GET DIAGNOSTICS affected = ROW_COUNT;
  IF affected <> 1 THEN RAISE EXCEPTION 'active comment edit no longer works'; END IF;

  BEGIN
    DELETE FROM public.comments WHERE id = created_comment;
    RAISE EXCEPTION 'direct hard deletion of comment was allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    DELETE FROM public.posts WHERE id = created_post;
    RAISE EXCEPTION 'direct hard deletion of post was allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    UPDATE public.comments SET deleted_at = now() WHERE id = created_comment;
    RAISE EXCEPTION 'direct comment soft deletion was allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    UPDATE public.posts SET deleted_at = now() WHERE id = created_post;
    RAISE EXCEPTION 'direct post soft deletion was allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  BEGIN
    INSERT INTO public.comments (post_id, author_id, content, deleted_at)
    VALUES (created_post, auth.uid(), 'already deleted', now());
    RAISE EXCEPTION 'direct insertion of a deleted comment was allowed';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
END;
$content_api_writes$;
RESET ROLE;

SET ROLE service_role;
UPDATE public.comments SET deleted_at = now() WHERE content = 'edited comment';
UPDATE public.posts SET deleted_at = now() WHERE content = 'edited post';
RESET ROLE;

DO $server_deletion$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.comments WHERE content = 'edited comment' AND deleted_at IS NOT NULL)
     OR NOT EXISTS (SELECT 1 FROM public.posts WHERE content = 'edited post' AND deleted_at IS NOT NULL) THEN
    RAISE EXCEPTION 'trusted server soft-deletion path lost access';
  END IF;
END;
$server_deletion$;

\echo 'Server-owned content deletion boundary tests passed'

DROP TABLE public.reposts CASCADE;
DROP TABLE public.post_reactions CASCADE;
DROP TABLE public.post_media CASCADE;
DROP TABLE public.comments CASCADE;
DROP TABLE public.posts CASCADE;
DROP TABLE public.profiles CASCADE;
DROP FUNCTION private.agore_current_user_is_active();

\echo 'SEC-05 active social write policy tests passed'
