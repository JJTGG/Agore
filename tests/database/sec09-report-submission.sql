\set ON_ERROR_STOP on
-- Disposable PostgreSQL fixture. Model existing report grants and target RLS.
-- Roll back the fixture schema so it does not affect the other security suites.
BEGIN;
CREATE SCHEMA IF NOT EXISTS auth;
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END
$roles$;
CREATE OR REPLACE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS
$$ SELECT nullif(current_setting('request.jwt.claim.sub', true), '')::uuid $$;
GRANT USAGE ON SCHEMA public, auth TO anon, authenticated, service_role;
DROP TABLE IF EXISTS public.reports, public.posts, public.comments, public.messages,
  public.conversations, public.profiles CASCADE;
CREATE TABLE public.profiles (id uuid PRIMARY KEY, account_status text NOT NULL);
CREATE TABLE public.posts (id uuid PRIMARY KEY, author_id uuid NOT NULL, deleted_at timestamptz, visible boolean NOT NULL);
CREATE TABLE public.comments (id uuid PRIMARY KEY, author_id uuid NOT NULL, deleted_at timestamptz, visible boolean NOT NULL);
CREATE TABLE public.messages (id uuid PRIMARY KEY, sender_id uuid, deleted_at timestamptz, visible boolean NOT NULL);
CREATE TABLE public.conversations (id uuid PRIMARY KEY, type text NOT NULL, visible boolean NOT NULL);
CREATE TABLE public.reports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reporter_id uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  target_type text NOT NULL CHECK (target_type IN ('profile','post','comment','message','group')),
  target_id uuid NOT NULL, reason text NOT NULL, details text,
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','reviewed','actioned','dismissed')),
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now()
);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.posts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reports ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.profiles, public.posts, public.comments, public.messages, public.conversations TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.reports TO anon, authenticated, service_role;
CREATE POLICY profiles_select_active ON public.profiles FOR SELECT TO authenticated USING (account_status = 'active' OR id = auth.uid());
CREATE POLICY posts_select_visible ON public.posts FOR SELECT TO authenticated USING (visible AND deleted_at IS NULL);
CREATE POLICY comments_select_visible ON public.comments FOR SELECT TO authenticated USING (visible AND deleted_at IS NULL);
CREATE POLICY messages_select_member ON public.messages FOR SELECT TO authenticated USING (visible AND deleted_at IS NULL);
CREATE POLICY conversations_select_member ON public.conversations FOR SELECT TO authenticated USING (visible);
CREATE POLICY reports_insert_self ON public.reports FOR INSERT TO authenticated WITH CHECK (reporter_id = auth.uid());
CREATE POLICY reports_select_self ON public.reports FOR SELECT TO authenticated USING (reporter_id = auth.uid());

INSERT INTO public.profiles VALUES
 ('00000000-0000-0000-0000-000000000001','disabled'),
 ('00000000-0000-0000-0000-000000000002','active'),
 ('00000000-0000-0000-0000-000000000003','active');
INSERT INTO public.posts VALUES
 ('10000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',NULL,true),
 ('10000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002',NULL,false),
 ('10000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000002',now(),true),
 ('10000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-000000000001',NULL,true);
INSERT INTO public.comments VALUES ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',NULL,true);
INSERT INTO public.messages VALUES
 ('30000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000002',NULL,true),
 ('30000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000002',NULL,false);
INSERT INTO public.conversations VALUES
 ('40000000-0000-0000-0000-000000000001','group',true),
 ('40000000-0000-0000-0000-000000000002','direct',true),
 ('40000000-0000-0000-0000-000000000003','group',false);

\ir ../../supabase/migrations/20261218182706_protect_report_submission_boundary.sql

CREATE FUNCTION public.sec09_expect_rejection(statement text, expected text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
  BEGIN
    EXECUTE statement;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = expected THEN RETURN; END IF;
    RAISE;
  END;
  RAISE EXCEPTION 'SEC09 expected rejection: %', statement;
END
$$;
CREATE FUNCTION public.sec09_report_sql(kind text, target uuid, reason text DEFAULT 'abuse', details text DEFAULT NULL) RETURNS text
LANGUAGE sql AS $$
 SELECT format('INSERT INTO public.reports(reporter_id,target_type,target_id,reason,details) VALUES (%L,%L,%L,%L,%L)',auth.uid(),kind,target,reason,details)
$$;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
-- Restricted reporter may submit legitimate reports and receive the defaults.
INSERT INTO public.reports(reporter_id,target_type,target_id,reason)
 VALUES (auth.uid(),'post','10000000-0000-0000-0000-000000000001','abuse')
 RETURNING id,status,created_at;
DO $$ BEGIN
 IF (SELECT count(*) FROM public.reports WHERE status='pending') <> 1 THEN RAISE EXCEPTION 'pending default missing'; END IF;
END $$;
SELECT public.sec09_expect_rejection(public.sec09_report_sql('post','10000000-0000-0000-0000-000000000001'),'23505');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('post','10000000-0000-0000-0000-000000000002'),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('post','10000000-0000-0000-0000-000000000003'),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('post','10000000-0000-0000-0000-000000000004'),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('post','10000000-0000-0000-0000-000000000099'),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('profile',auth.uid()),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('profile','00000000-0000-0000-0000-000000000002',repeat('a',101)),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('profile','00000000-0000-0000-0000-000000000002',E' \t\n'),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('profile','00000000-0000-0000-0000-000000000002','abuse',repeat('a',2001)),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('message','30000000-0000-0000-0000-000000000002'),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('group','40000000-0000-0000-0000-000000000002'),'42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('group','40000000-0000-0000-0000-000000000003'),'42501');
SELECT public.sec09_expect_rejection($q$INSERT INTO public.reports(reporter_id,target_type,target_id,reason,status) VALUES (auth.uid(),'profile','00000000-0000-0000-0000-000000000002','abuse','actioned')$q$,'42501');
SELECT public.sec09_expect_rejection($q$INSERT INTO public.reports(reporter_id,target_type,target_id,reason,created_at) VALUES (auth.uid(),'profile','00000000-0000-0000-0000-000000000002','abuse',now())$q$,'42501');
SELECT public.sec09_expect_rejection($q$INSERT INTO public.reports(reporter_id,target_type,target_id,reason) VALUES ('00000000-0000-0000-0000-000000000003','profile','00000000-0000-0000-0000-000000000002','abuse')$q$,'42501');
SELECT public.sec09_expect_rejection('UPDATE public.reports SET status=''dismissed''','42501');
SELECT public.sec09_expect_rejection('DELETE FROM public.reports','42501');
INSERT INTO public.reports(reporter_id,target_type,target_id,reason) VALUES
 (auth.uid(),'profile','00000000-0000-0000-0000-000000000002','abuse'),
 (auth.uid(),'comment','20000000-0000-0000-0000-000000000001','abuse'),
 (auth.uid(),'message','30000000-0000-0000-0000-000000000001','abuse'),
 (auth.uid(),'group','40000000-0000-0000-0000-000000000001','abuse');
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000003',true);
DO $$ BEGIN
 IF EXISTS(SELECT 1 FROM public.reports) THEN RAISE EXCEPTION 'report visibility leaked'; END IF;
END $$;
INSERT INTO public.reports(reporter_id,target_type,target_id,reason) VALUES
 (auth.uid(),'post','10000000-0000-0000-0000-000000000001','abuse');
RESET ROLE;
SET LOCAL ROLE service_role;
UPDATE public.reports SET status='dismissed' WHERE reporter_id='00000000-0000-0000-0000-000000000001' AND target_type='post';
RESET ROLE;
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',true);
INSERT INTO public.reports(reporter_id,target_type,target_id,reason) VALUES
 (auth.uid(),'post','10000000-0000-0000-0000-000000000001','abuse again');
RESET ROLE;
SET LOCAL ROLE anon;
SELECT public.sec09_expect_rejection('SELECT * FROM public.reports','42501');
SELECT public.sec09_expect_rejection(public.sec09_report_sql('profile','00000000-0000-0000-0000-000000000002'),'42501');
RESET ROLE;
ROLLBACK;
\echo SEC-09 report submission regression passed
