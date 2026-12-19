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
-- SEC-12 uses the now-hardened visibility policies above.
INSERT INTO public.blocks VALUES ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000001');
ALTER TABLE public.posts ADD COLUMN created_at timestamptz NOT NULL DEFAULT '2026-12-19 01:00:00.123456+00';
ALTER TABLE public.reposts ADD COLUMN id uuid NOT NULL DEFAULT gen_random_uuid(), ADD COLUMN created_at timestamptz NOT NULL DEFAULT '2026-12-19 01:00:00.123456+00';
ALTER TABLE public.post_reactions ADD COLUMN created_at timestamptz NOT NULL DEFAULT now(), ADD PRIMARY KEY(post_id,user_id);
ALTER TABLE public.reposts ADD UNIQUE(post_id,user_id);
DROP TABLE IF EXISTS public.follows CASCADE;
CREATE TABLE public.follows(follower_id uuid NOT NULL,following_id uuid NOT NULL);
GRANT SELECT ON public.follows TO authenticated;
INSERT INTO public.follows VALUES ('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000004');
GRANT INSERT,UPDATE,DELETE ON public.comments,public.reposts,public.post_reactions TO authenticated;
CREATE POLICY comments_insert_self ON public.comments FOR INSERT TO authenticated WITH CHECK(author_id=auth.uid());
CREATE POLICY reposts_insert_self ON public.reposts FOR INSERT TO authenticated WITH CHECK(user_id=auth.uid());
CREATE POLICY post_reactions_insert_self ON public.post_reactions FOR INSERT TO authenticated WITH CHECK(user_id=auth.uid());
CREATE POLICY post_reactions_update_self ON public.post_reactions FOR UPDATE TO authenticated USING(user_id=auth.uid()) WITH CHECK(user_id=auth.uid());

\ir ../../supabase/migrations/20261219051159_enforce_visible_social_interaction_targets.sql
CREATE FUNCTION public.sec12_expect_rejection(statement text, expected text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
  BEGIN EXECUTE statement;
  EXCEPTION WHEN OTHERS THEN IF SQLSTATE=expected THEN RETURN; END IF; RAISE;
  END;
  RAISE EXCEPTION 'SEC12 expected rejection: %',statement;
END
$$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
SELECT public.sec12_expect_rejection($q$INSERT INTO public.comments VALUES ('20000000-0000-0000-0000-000000000009','10000000-0000-0000-0000-000000000002',auth.uid(),NULL)$q$,'42501');
SELECT public.sec12_expect_rejection($q$INSERT INTO public.post_reactions(post_id,user_id,reaction_type) VALUES ('10000000-0000-0000-0000-000000000002',auth.uid(),'like')$q$,'42501');
SELECT public.sec12_expect_rejection($q$INSERT INTO public.reposts(post_id,user_id) VALUES ('10000000-0000-0000-0000-000000000003',auth.uid())$q$,'42501');
SELECT public.sec12_expect_rejection($q$INSERT INTO public.post_reactions(post_id,user_id,reaction_type) VALUES ('10000000-0000-0000-0000-000000000006',auth.uid(),'like')$q$,'42501');
SELECT public.sec12_expect_rejection($q$INSERT INTO public.reposts(post_id,user_id) VALUES ('10000000-0000-0000-0000-000000000005',auth.uid())$q$,'42501');
SELECT public.sec12_expect_rejection($q$INSERT INTO public.reposts(post_id,user_id,created_at) VALUES ('10000000-0000-0000-0000-000000000004',auth.uid(),now())$q$,'42501');
INSERT INTO public.reposts(post_id,user_id) VALUES ('10000000-0000-0000-0000-000000000004',auth.uid()) ON CONFLICT(post_id,user_id) DO NOTHING;
INSERT INTO public.post_reactions(post_id,user_id,reaction_type) VALUES ('10000000-0000-0000-0000-000000000004',auth.uid(),'love');
INSERT INTO public.post_reactions(post_id,user_id,reaction_type) VALUES ('10000000-0000-0000-0000-000000000004',auth.uid(),'like')
 ON CONFLICT(post_id,user_id) DO UPDATE SET post_id=EXCLUDED.post_id,user_id=EXCLUDED.user_id,reaction_type=EXCLUDED.reaction_type;
SELECT public.sec12_expect_rejection($q$UPDATE public.post_reactions SET post_id='10000000-0000-0000-0000-000000000001' WHERE user_id=auth.uid()$q$,'42501');
SELECT public.sec12_expect_rejection($q$UPDATE public.post_reactions SET created_at=now() WHERE user_id=auth.uid()$q$,'42501');

DO $$
DECLARE
  row1 record; row2 record; row3 record; row4 record;
BEGIN
  IF (SELECT count(*) FROM public.agore_feed_activity_page('for-you',50))<>4 THEN RAISE EXCEPTION 'incorrect mixed feed'; END IF;
  IF (SELECT count(*) FROM public.agore_feed_activity_page('following',50))<>2 THEN RAISE EXCEPTION 'incorrect following feed'; END IF;
  IF (SELECT count(*) FROM public.agore_feed_activity_page('likes',50))<>1 THEN RAISE EXCEPTION 'incorrect likes feed'; END IF;
  SELECT * INTO row1 FROM public.agore_feed_activity_page('for-you',1) LIMIT 1;
  SELECT * INTO row2 FROM public.agore_feed_activity_page('for-you',1,row1.feed_at,row1.kind,row1.activity_id) LIMIT 1;
  SELECT * INTO row3 FROM public.agore_feed_activity_page('for-you',1,row2.feed_at,row2.kind,row2.activity_id) LIMIT 1;
  SELECT * INTO row4 FROM public.agore_feed_activity_page('for-you',1,row3.feed_at,row3.kind,row3.activity_id) LIMIT 1;
  IF row1.kind<>'repost' OR row2.kind<>'repost' OR row3.kind<>'original' OR row4.kind<>'original'
     OR row1.activity_id=row2.activity_id OR row3.activity_id=row4.activity_id
     OR row4.feed_at<>'2026-12-19 01:00:00.123456+00'::timestamptz
     OR EXISTS(SELECT 1 FROM public.agore_feed_activity_page('for-you',1,row4.feed_at,row4.kind,row4.activity_id)) THEN
    RAISE EXCEPTION 'keyset order or termination incorrect';
  END IF;
END $$;
SELECT public.sec12_expect_rejection($q$SELECT * FROM public.agore_feed_activity_page('likes',1,now(),'original','10000000-0000-0000-0000-000000000001')$q$,'22023');
SELECT public.sec12_expect_rejection($q$SELECT * FROM public.agore_feed_activity_page('for-you',1,now())$q$,'22023');
RESET ROLE;
DO $$ BEGIN
 IF has_function_privilege('anon','public.agore_feed_activity_page(text,integer,timestamptz,text,uuid)','EXECUTE') THEN RAISE EXCEPTION 'anon feed access leaked'; END IF;
END $$;
-- SEC-15 direct graph reads and viewer-scoped profile hydration.
ALTER TABLE public.follows ENABLE ROW LEVEL SECURITY;
CREATE POLICY follows_select_authenticated ON public.follows FOR SELECT TO authenticated USING(true);
INSERT INTO public.follows VALUES
 ('00000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000004'),
 ('00000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000004'),
 ('00000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-000000000004'),
 ('00000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000001'),
 ('00000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000002');
\ir ../../supabase/migrations/20261219120200_enforce_social_graph_visibility.sql
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.follows)<>2 THEN RAISE EXCEPTION 'graph visibility leaked hidden relationships'; END IF;
 IF (SELECT count(*) FROM public.follows WHERE following_id='00000000-0000-0000-0000-000000000004')<>1 THEN RAISE EXCEPTION 'viewer-specific follower count incorrect'; END IF;
 IF (SELECT count(*) FROM public.agore_visible_social_profiles)<>2 OR NOT EXISTS(SELECT 1 FROM public.agore_visible_social_profiles WHERE id=auth.uid()) THEN
  RAISE EXCEPTION 'social profiles visibility or self contract incorrect';
 END IF;
 IF EXISTS(SELECT 1 FROM public.agore_discoverable_profiles WHERE id=auth.uid()) THEN RAISE EXCEPTION 'discovery self exclusion regressed'; END IF;
 IF (SELECT count(*) FROM public.agore_feed_activity_page('following',50))<>2 THEN RAISE EXCEPTION 'following feed regressed'; END IF;
END $$;
RESET ROLE;
DELETE FROM public.blocks WHERE blocker_id='00000000-0000-0000-0000-000000000002';
SET LOCAL ROLE authenticated;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.follows)<>4 THEN RAISE EXCEPTION 'unblocking did not restore graph visibility'; END IF;
 IF (SELECT count(*) FROM public.agore_visible_social_profiles)<>3 THEN RAISE EXCEPTION 'unblocking did not restore profile'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF has_table_privilege('anon','public.agore_visible_social_profiles','SELECT') OR has_table_privilege('authenticated','public.agore_visible_social_profiles','INSERT') THEN RAISE EXCEPTION 'social view grant leak'; END IF;
END $$;
ALTER TABLE public.follows ADD COLUMN created_at timestamptz NOT NULL DEFAULT '2026-12-19 01:00:00.123456+00';
\ir ../../supabase/migrations/20261219120500_paginate_visible_social_connections.sql
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000004',true);
DO $$ DECLARE first_row record; second_row record; third_row record; BEGIN
 IF (SELECT count(*) FROM public.agore_connection_page(auth.uid(),'followers',50))<>3 THEN RAISE EXCEPTION 'visible follower total incorrect'; END IF;
 IF (SELECT count(*) FROM public.agore_connection_page(auth.uid(),'following',50))<>2 THEN RAISE EXCEPTION 'visible following total incorrect'; END IF;
 SELECT * INTO first_row FROM public.agore_connection_page(auth.uid(),'followers',1) LIMIT 1;
 SELECT * INTO second_row FROM public.agore_connection_page(auth.uid(),'followers',1,first_row.created_at,first_row.id) LIMIT 1;
 SELECT * INTO third_row FROM public.agore_connection_page(auth.uid(),'followers',1,second_row.created_at,second_row.id) LIMIT 1;
 IF first_row.id<>'00000000-0000-0000-0000-000000000003' OR second_row.id<>'00000000-0000-0000-0000-000000000002'
 OR third_row.id<>'00000000-0000-0000-0000-000000000001'
 OR third_row.created_at<>'2026-12-19 01:00:00.123456+00'
 OR EXISTS(SELECT 1 FROM public.agore_connection_page(auth.uid(),'followers',1,third_row.created_at,third_row.id))
 THEN RAISE EXCEPTION 'connection cursor skipped/duplicated tied records'; END IF;
END $$;
SELECT public.sec12_expect_rejection($q$SELECT * FROM public.agore_connection_page(auth.uid(),'unknown',10)$q$,'22023');
SELECT public.sec12_expect_rejection($q$SELECT * FROM public.agore_connection_page(auth.uid(),'followers',10,now())$q$,'22023');
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
DO $$ BEGIN
 IF (SELECT count(*) FROM public.agore_connection_page('00000000-0000-0000-0000-000000000004','followers',50))<>2 THEN RAISE EXCEPTION 'viewer-blocked connection leaked'; END IF;
END $$;
RESET ROLE;
DO $$ BEGIN
 IF has_function_privilege('anon','public.agore_connection_page(uuid,text,integer,timestamptz,uuid)','EXECUTE') THEN RAISE EXCEPTION 'anonymous graph access'; END IF;
END $$;
ROLLBACK;
\echo SEC-11/12/15/18 social visibility and pagination regressions passed
