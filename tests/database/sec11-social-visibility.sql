\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS auth;
DO $roles$
BEGIN
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END
$roles$;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
GRANT USAGE ON SCHEMA public,private,auth TO authenticated;
DROP TABLE IF EXISTS public.post_media, public.comment_media, public.post_reactions, public.reposts,
 public.comments, public.posts, public.blocks, public.profiles CASCADE;
CREATE TABLE public.profiles(id uuid PRIMARY KEY,account_status text NOT NULL,display_name text,username text,bio text,avatar_path text,created_at timestamptz DEFAULT now());
CREATE TABLE public.blocks(blocker_id uuid NOT NULL,blocked_id uuid NOT NULL,PRIMARY KEY(blocker_id,blocked_id));
CREATE TABLE public.posts(id uuid PRIMARY KEY,author_id uuid NOT NULL,deleted_at timestamptz);
CREATE TABLE public.comments(id uuid PRIMARY KEY,post_id uuid NOT NULL,author_id uuid NOT NULL,deleted_at timestamptz);
CREATE TABLE public.post_media(post_id uuid NOT NULL);
CREATE TABLE public.comment_media(comment_id uuid NOT NULL);
CREATE TABLE public.reposts(post_id uuid NOT NULL,user_id uuid NOT NULL);
CREATE TABLE public.post_reactions(post_id uuid NOT NULL,user_id uuid NOT NULL,reaction_type text NOT NULL);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blocks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.posts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_media ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comment_media ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reposts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_reactions ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.profiles,public.blocks,public.posts,public.comments,public.post_media,public.comment_media,public.reposts,public.post_reactions TO authenticated;
CREATE POLICY profiles_select_active ON public.profiles FOR SELECT TO authenticated USING(account_status='active');
CREATE POLICY blocks_select_self ON public.blocks FOR SELECT TO authenticated USING(blocker_id=auth.uid());
-- Model the existing block-table visibility trap: the inverse predicate
-- cannot see an incoming block under blocks_select_self.
CREATE POLICY posts_select_visible ON public.posts FOR SELECT TO authenticated USING(
 deleted_at IS NULL AND EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=posts.author_id AND p.account_status='active')
 AND NOT EXISTS(SELECT 1 FROM public.blocks b WHERE (b.blocker_id=auth.uid() AND b.blocked_id=posts.author_id) OR (b.blocked_id=auth.uid() AND b.blocker_id=posts.author_id)));
CREATE POLICY comments_select_visible ON public.comments FOR SELECT TO authenticated USING(
 deleted_at IS NULL AND EXISTS(SELECT 1 FROM public.posts p WHERE p.id=comments.post_id)
 AND EXISTS(SELECT 1 FROM public.profiles p WHERE p.id=comments.author_id AND p.account_status='active'));
CREATE POLICY post_media_select_visible ON public.post_media FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.posts p WHERE p.id=post_media.post_id));
CREATE POLICY comment_media_select_visible ON public.comment_media FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.comments c WHERE c.id=comment_media.comment_id));
CREATE POLICY reposts_select ON public.reposts FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.posts p WHERE p.id=reposts.post_id));
CREATE POLICY post_reactions_select ON public.post_reactions FOR SELECT TO authenticated USING(EXISTS(SELECT 1 FROM public.posts p WHERE p.id=post_reactions.post_id));

INSERT INTO public.profiles(id,account_status) VALUES
 ('00000000-0000-0000-0000-000000000001','active'),
 ('00000000-0000-0000-0000-000000000002','active'),
 ('00000000-0000-0000-0000-000000000003','active'),
 ('00000000-0000-0000-0000-000000000004','active'),
 ('00000000-0000-0000-0000-000000000005','disabled');
INSERT INTO public.blocks VALUES
 ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001'),
 ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000003');
INSERT INTO public.posts VALUES
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001',NULL),
 ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002',NULL),
 ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000003',NULL),
 ('10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004',NULL),
 ('10000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000005',NULL),
 ('10000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-000000000004',now());
INSERT INTO public.post_media SELECT id FROM public.posts;
INSERT INTO public.comments VALUES
 ('20000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000002',NULL),
 ('20000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000003',NULL),
 ('20000000-0000-0000-0000-000000000003','10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000004',NULL);
INSERT INTO public.comment_media SELECT id FROM public.comments;
INSERT INTO public.reposts SELECT post_id,author_id FROM public.comments;
INSERT INTO public.post_reactions SELECT post_id,author_id,'like' FROM public.comments;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.posts WHERE id='10000000-0000-0000-0000-000000000002') THEN RAISE EXCEPTION 'baseline incoming-block bug not reproduced'; END IF;
END $$;
RESET ROLE;

\ir ../../supabase/migrations/20261013055221_agore_feed_interaction_summaries_and_index_cleanup.sql
\ir ../../supabase/migrations/20261219050902_enforce_bidirectional_social_visibility.sql

SET LOCAL ROLE authenticated;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.blocks)<>1 THEN RAISE EXCEPTION 'block records exposed'; END IF;
 IF (SELECT count(*) FROM public.posts)<>2 OR (SELECT count(*) FROM public.post_media)<>2 THEN RAISE EXCEPTION 'post/media visibility incorrect'; END IF;
 IF (SELECT count(*) FROM public.comments)<>1 OR (SELECT count(*) FROM public.comment_media)<>1 THEN RAISE EXCEPTION 'comment/media visibility incorrect'; END IF;
 IF (SELECT count(*) FROM public.reposts)<>1 OR (SELECT count(*) FROM public.post_reactions)<>1 THEN RAISE EXCEPTION 'interaction visibility incorrect'; END IF;
 IF (SELECT array_agg(id) FROM public.agore_discoverable_profiles) IS DISTINCT FROM ARRAY['00000000-0000-0000-0000-000000000004'::uuid] THEN RAISE EXCEPTION 'discovery visibility incorrect'; END IF;
 IF (SELECT count(*) FROM public.profiles)<>4 THEN RAISE EXCEPTION 'normal profile access changed'; END IF;
 IF EXISTS(SELECT 1 FROM public.agore_post_interaction_summaries(ARRAY['10000000-0000-0000-0000-000000000002'::uuid])) THEN RAISE EXCEPTION 'blocked post summary leaked'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.agore_post_interaction_summaries(ARRAY['10000000-0000-0000-0000-000000000004'::uuid]) WHERE like_count=1 AND repost_count=1 AND comment_count=1) THEN RAISE EXCEPTION 'visible summary incorrect'; END IF;
END $$;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000002',true);
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.posts WHERE author_id='00000000-0000-0000-0000-000000000001') THEN RAISE EXCEPTION 'reverse viewer visibility incorrect'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.posts WHERE author_id=auth.uid()) THEN RAISE EXCEPTION 'own post missing'; END IF;
END $$;
RESET ROLE;
DELETE FROM public.blocks WHERE blocker_id='00000000-0000-0000-0000-000000000002';
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
DO $$ BEGIN
 IF NOT EXISTS(SELECT 1 FROM public.posts WHERE author_id='00000000-0000-0000-0000-000000000002') THEN RAISE EXCEPTION 'unblock did not restore visibility'; END IF;
 IF (SELECT count(*) FROM public.agore_discoverable_profiles)<>2 THEN RAISE EXCEPTION 'unblock did not restore discovery'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF has_table_privilege('anon','public.agore_discoverable_profiles','SELECT') OR has_table_privilege('authenticated','public.agore_discoverable_profiles','INSERT') OR has_function_privilege('anon','private.agore_social_target_unblocked(uuid)','EXECUTE') THEN RAISE EXCEPTION 'unintended grants'; END IF;
END $$;
ROLLBACK;
\echo SEC-11 social visibility regression passed
