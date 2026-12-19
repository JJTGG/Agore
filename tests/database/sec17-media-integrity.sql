\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA IF NOT EXISTS auth;
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS storage;
DO $roles$
BEGIN
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
 IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END $roles$;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $function$
 SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid
$function$;
GRANT USAGE ON SCHEMA auth,private,public TO authenticated;
-- Account/MFA policy decisions have independent SEC-05/13 fixtures.
CREATE OR REPLACE FUNCTION private.agore_session_satisfies_mfa() RETURNS boolean LANGUAGE sql STABLE AS 'SELECT true';
CREATE OR REPLACE FUNCTION private.agore_current_user_is_active() RETURNS boolean LANGUAGE sql STABLE AS 'SELECT true';
DROP TABLE IF EXISTS public.post_media,public.comment_media,public.posts,storage.objects CASCADE;
CREATE TABLE storage.objects(bucket_id text,name text,metadata jsonb,PRIMARY KEY(bucket_id,name));
CREATE TABLE public.posts(id uuid PRIMARY KEY,author_id uuid NOT NULL,deleted_at timestamptz);
CREATE TABLE public.post_media(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),post_id uuid NOT NULL REFERENCES public.posts,storage_path text NOT NULL,mime_type text NOT NULL,size_bytes bigint NOT NULL,width integer,height integer,sort_order integer NOT NULL,created_at timestamptz DEFAULT now());
CREATE TABLE public.comment_media(id uuid PRIMARY KEY DEFAULT gen_random_uuid(),storage_path text NOT NULL);
ALTER TABLE public.posts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_media ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comment_media ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.posts TO authenticated;
GRANT ALL ON public.post_media,public.comment_media TO authenticated;
GRANT ALL ON public.post_media,public.comment_media TO service_role;
CREATE POLICY post_visible ON public.posts FOR SELECT TO authenticated USING(true);
CREATE POLICY media_owner ON public.post_media FOR ALL TO authenticated USING(EXISTS(SELECT 1 FROM public.posts p WHERE p.id=post_id AND p.author_id=auth.uid())) WITH CHECK(EXISTS(SELECT 1 FROM public.posts p WHERE p.id=post_id AND p.author_id=auth.uid()));
CREATE POLICY comment_media_owner ON public.comment_media FOR ALL TO authenticated USING(true) WITH CHECK(true);
INSERT INTO public.posts(id,author_id) VALUES
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000001'),
 ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002');
INSERT INTO storage.objects VALUES
 ('post-media','10000000-0000-0000-0000-000000000001/a.jpg','{"size":100,"mimetype":"image/jpeg"}'),
 ('post-media','10000000-0000-0000-0000-000000000001/b.jpg','{"size":200,"mimetype":"image/jpeg"}'),
 ('post-media','10000000-0000-0000-0000-000000000002/c.jpg','{"size":100,"mimetype":"image/jpeg"}'),
 ('comment-media','10000000-0000-0000-0000-000000000001/wrong-bucket.jpg','{"size":100,"mimetype":"image/jpeg"}');
\ir ../../supabase/migrations/20261219120400_enforce_post_media_integrity.sql
CREATE FUNCTION public.sec17_expect_rejection(statement text,expected text) RETURNS void LANGUAGE plpgsql SECURITY INVOKER AS $function$
BEGIN
 BEGIN EXECUTE statement;
 EXCEPTION WHEN OTHERS THEN IF SQLSTATE=expected THEN RETURN; END IF; RAISE; END;
 RAISE EXCEPTION 'expected rejection: %',statement;
END $function$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order)
VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001/a.jpg','image/jpeg',100,0);
SELECT public.sec17_expect_rejection($q$INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order) VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000002/c.jpg','image/jpeg',100,1)$q$,'23514');
SELECT public.sec17_expect_rejection($q$INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order) VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001/wrong-bucket.jpg','image/jpeg',100,1)$q$,'23514');
SELECT public.sec17_expect_rejection($q$INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order) VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001/b.jpg','image/png',200,1)$q$,'23514');
SELECT public.sec17_expect_rejection($q$INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order) VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001/b.jpg','image/jpeg',200,10)$q$,'23514');
SELECT public.sec17_expect_rejection($q$INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order) VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001/b.jpg','image/jpeg',200,0)$q$,'23505');
SELECT public.sec17_expect_rejection($q$INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order) VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001/a.jpg','image/jpeg',100,1)$q$,'23505');
SELECT public.sec17_expect_rejection($q$INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order) VALUES ('10000000-0000-0000-0000-000000000002','10000000-0000-0000-0000-000000000002/c.jpg','image/jpeg',100,0)$q$,'42501');
SELECT public.sec17_expect_rejection($q$UPDATE public.post_media SET storage_path='changed'$q$,'42501');
SELECT public.sec17_expect_rejection($q$DELETE FROM public.post_media$q$,'42501');
SELECT public.sec17_expect_rejection($q$INSERT INTO public.comment_media(storage_path) VALUES ('forged')$q$,'42501');
INSERT INTO public.post_media(post_id,storage_path,mime_type,size_bytes,sort_order)
VALUES ('10000000-0000-0000-0000-000000000001','10000000-0000-0000-0000-000000000001/b.jpg','image/jpeg',200,1);
RESET ROLE;
SET LOCAL ROLE service_role;
INSERT INTO public.comment_media(storage_path) VALUES ('server-validated');
DELETE FROM public.post_media;
RESET ROLE;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.comment_media)<>1 OR EXISTS(SELECT 1 FROM public.post_media) THEN RAISE EXCEPTION 'server cleanup contract broke'; END IF;
END $$;
ROLLBACK;
\echo SEC-17 media integrity regressions passed
