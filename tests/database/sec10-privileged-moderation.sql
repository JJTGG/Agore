\set ON_ERROR_STOP on
BEGIN;
CREATE SCHEMA IF NOT EXISTS private;
DO $roles$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'anon') THEN CREATE ROLE anon NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'authenticated') THEN CREATE ROLE authenticated NOLOGIN; END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'service_role') THEN CREATE ROLE service_role NOLOGIN BYPASSRLS; END IF;
END
$roles$;
GRANT USAGE ON SCHEMA public TO anon, authenticated, service_role;
DROP TABLE IF EXISTS private.admin_audit_events, private.admin_users, public.reports,
 public.posts, public.comments, public.messages, public.profiles CASCADE;
CREATE TABLE public.profiles (id uuid PRIMARY KEY, account_status text NOT NULL, updated_at timestamptz DEFAULT now());
CREATE TABLE private.admin_users (user_id uuid PRIMARY KEY REFERENCES public.profiles(id), role text NOT NULL, is_active boolean NOT NULL);
CREATE TABLE public.reports (id uuid PRIMARY KEY, reporter_id uuid NOT NULL, target_type text NOT NULL,
 target_id uuid NOT NULL, reason text NOT NULL, status text NOT NULL, updated_at timestamptz DEFAULT now());
CREATE TABLE public.posts (id uuid PRIMARY KEY, deleted_at timestamptz, updated_at timestamptz DEFAULT now());
CREATE TABLE public.comments (LIKE public.posts INCLUDING ALL);
CREATE TABLE public.messages (LIKE public.posts INCLUDING ALL);
ALTER TABLE public.posts ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON public.posts TO authenticated;
CREATE POLICY visible_posts ON public.posts FOR SELECT TO authenticated USING (deleted_at IS NULL);

INSERT INTO public.profiles(id,account_status) VALUES
 ('00000000-0000-0000-0000-000000000001','active'),
 ('00000000-0000-0000-0000-000000000002','active'),
 ('00000000-0000-0000-0000-000000000003','disabled'),
 ('00000000-0000-0000-0000-000000000004','active'),
 ('00000000-0000-0000-0000-000000000005','active'),
 ('00000000-0000-0000-0000-000000000006','deleted'),
 ('00000000-0000-0000-0000-000000000007','active'),
 ('00000000-0000-0000-0000-000000000008','active');
INSERT INTO private.admin_users VALUES
 ('00000000-0000-0000-0000-000000000001','platform_admin',true),
 ('00000000-0000-0000-0000-000000000002','moderator',true),
 ('00000000-0000-0000-0000-000000000003','support_staff',true),
 ('00000000-0000-0000-0000-000000000004','platform_admin',false),
 ('00000000-0000-0000-0000-000000000007','analyst',true);
INSERT INTO public.posts(id) VALUES ('10000000-0000-0000-0000-000000000001');
INSERT INTO public.reports(id,reporter_id,target_type,target_id,reason,status) VALUES
 ('20000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005','post','10000000-0000-0000-0000-000000000001','abuse','pending'),
 ('20000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-000000000005','profile','00000000-0000-0000-0000-000000000008','abuse','pending'),
 ('20000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-000000000005','profile','00000000-0000-0000-0000-000000000004','abuse','pending');

\ir ../../supabase/migrations/20261011144123_agore_platform_admin_v0.sql
\ir ../../supabase/migrations/20261219050039_harden_privileged_moderation_actors.sql

CREATE FUNCTION public.sec10_expect_rejection(statement text, expected text) RETURNS void
LANGUAGE plpgsql SECURITY INVOKER AS $$
BEGIN
  BEGIN
    EXECUTE statement;
  EXCEPTION WHEN OTHERS THEN
    IF SQLSTATE = expected THEN RETURN; END IF;
    RAISE;
  END;
  RAISE EXCEPTION 'SEC10 expected rejection: %', statement;
END
$$;
DO $$
BEGIN
  IF has_function_privilege('authenticated','public.agore_admin_apply_report_action(uuid,uuid,text,text)','EXECUTE')
     OR has_function_privilege('anon','public.agore_admin_set_account_status(uuid,uuid,text,text)','EXECUTE')
     OR has_function_privilege('authenticated','public.agore_is_support_staff(uuid)','EXECUTE')
  THEN RAISE EXCEPTION 'privileged execution leaked'; END IF;
END $$;

SET LOCAL ROLE service_role;
DO $$
BEGIN
  IF NOT public.agore_is_support_staff('00000000-0000-0000-0000-000000000001')
     OR public.agore_is_support_staff('00000000-0000-0000-0000-000000000003')
     OR public.agore_is_support_staff('00000000-0000-0000-0000-000000000004')
     OR public.agore_is_support_staff('00000000-0000-0000-0000-000000000002')
     OR public.agore_is_support_staff(NULL)
  THEN RAISE EXCEPTION 'support actor status/role check failed'; END IF;
END $$;
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000004','20000000-0000-0000-0000-000000000001','remove_content')$q$,'42501');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000003','20000000-0000-0000-0000-000000000001','remove_content')$q$,'42501');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000007','20000000-0000-0000-0000-000000000001','remove_content')$q$,'42501');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000002','disable_account')$q$,'42501');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000003','disable_account')$q$,'55000');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000001',NULL)$q$,'22023');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_set_account_status('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005',NULL)$q$,'22023');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_set_account_status('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000004','disabled')$q$,'55000');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_set_account_status('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000006','active')$q$,'55000');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_set_account_status('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000005','disabled',repeat('a',1001))$q$,'22023');
SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','remove_content');
SELECT public.sec10_expect_rejection($q$SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000002','20000000-0000-0000-0000-000000000001','remove_content')$q$,'55000');
SELECT public.agore_admin_apply_report_action('00000000-0000-0000-0000-000000000001','20000000-0000-0000-0000-000000000002','disable_account');
SELECT public.agore_admin_set_account_status('00000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-000000000008','active');
RESET ROLE;

DO $$
BEGIN
  IF (SELECT count(*) FROM private.admin_audit_events) <> 3 THEN RAISE EXCEPTION 'audit count mismatch'; END IF;
  IF (SELECT count(*) FROM public.reports WHERE status='actioned') <> 2 THEN RAISE EXCEPTION 'report resolution mismatch'; END IF;
  IF NOT EXISTS(SELECT 1 FROM public.posts WHERE deleted_at IS NOT NULL) THEN RAISE EXCEPTION 'post removal missing'; END IF;
  IF (SELECT account_status FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000008') <> 'active' THEN RAISE EXCEPTION 'reactivation missing'; END IF;
END $$;
SET LOCAL ROLE authenticated;
DO $$ BEGIN
  IF EXISTS(SELECT 1 FROM public.posts) THEN RAISE EXCEPTION 'moderated post still visible'; END IF;
END $$;
RESET ROLE;
ROLLBACK;
\echo SEC-10 privileged moderation regression passed
