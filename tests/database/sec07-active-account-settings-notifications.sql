\set ON_ERROR_STOP on

-- Disposable PostgreSQL fixture. Minimal owner-scoped permissive policies model
-- the existing production write permissions. The actual SEC-05 and SEC-07
-- migrations are applied; this does not recreate the full production schema.
CREATE SCHEMA IF NOT EXISTS private;
CREATE SCHEMA IF NOT EXISTS auth;

DROP TABLE IF EXISTS public.notification_preferences CASCADE;
DROP TABLE IF EXISTS public.notifications CASCADE;
DROP TABLE IF EXISTS public.user_settings CASCADE;
DROP TABLE IF EXISTS public.push_subscriptions CASCADE;
DROP TABLE IF EXISTS public.profile_pinned_posts CASCADE;
DROP TABLE IF EXISTS public.profiles CASCADE;
DROP FUNCTION IF EXISTS private.agore_current_user_is_active();

CREATE TABLE public.profiles (
  id uuid PRIMARY KEY,
  account_status text NOT NULL CHECK (account_status IN ('active', 'disabled', 'deleted'))
);
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
GRANT USAGE ON SCHEMA public, auth, private TO authenticated, service_role;
GRANT SELECT ON public.profiles TO authenticated;
CREATE POLICY sec07_profile_owner ON public.profiles FOR SELECT TO authenticated
USING (id = (SELECT auth.uid()));

-- Prerequisite tables for the actual SEC-05 helper migration.
CREATE TABLE public.posts (id uuid PRIMARY KEY, author_id uuid NOT NULL);
CREATE TABLE public.comments (id uuid PRIMARY KEY, author_id uuid NOT NULL);
CREATE TABLE public.post_media (post_id uuid NOT NULL);
CREATE TABLE public.post_reactions (user_id uuid NOT NULL);
CREATE TABLE public.reposts (user_id uuid NOT NULL);
\ir ../../supabase/migrations/20261217192700_enforce_active_social_write_policies.sql

CREATE TABLE public.notification_preferences (id integer PRIMARY KEY, user_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.notification_preferences ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.notification_preferences TO authenticated, service_role;
CREATE POLICY sec07_notification_preferences_read ON public.notification_preferences FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_notification_preferences_insert ON public.notification_preferences FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_notification_preferences_update ON public.notification_preferences FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid()))
WITH CHECK (user_id = (SELECT auth.uid()));

CREATE TABLE public.notifications (id integer PRIMARY KEY, recipient_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.notifications TO authenticated, service_role;
CREATE POLICY sec07_notifications_read ON public.notifications FOR SELECT TO authenticated USING (recipient_id = (SELECT auth.uid()));
CREATE POLICY sec07_notifications_update ON public.notifications FOR UPDATE TO authenticated
USING (recipient_id = (SELECT auth.uid()))
WITH CHECK (recipient_id = (SELECT auth.uid()));

CREATE TABLE public.user_settings (id integer PRIMARY KEY, user_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.user_settings ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.user_settings TO authenticated, service_role;
CREATE POLICY sec07_user_settings_read ON public.user_settings FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_user_settings_insert ON public.user_settings FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_user_settings_update ON public.user_settings FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid()))
WITH CHECK (user_id = (SELECT auth.uid()));

CREATE TABLE public.push_subscriptions (id integer PRIMARY KEY, user_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.push_subscriptions ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.push_subscriptions TO authenticated, service_role;
CREATE POLICY sec07_push_subscriptions_read ON public.push_subscriptions FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_push_subscriptions_insert ON public.push_subscriptions FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_push_subscriptions_update ON public.push_subscriptions FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid()))
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_push_subscriptions_delete ON public.push_subscriptions FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()));

CREATE TABLE public.profile_pinned_posts (id integer PRIMARY KEY, user_id uuid NOT NULL, payload text NOT NULL);
ALTER TABLE public.profile_pinned_posts ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.profile_pinned_posts TO authenticated, service_role;
CREATE POLICY sec07_profile_pinned_posts_read ON public.profile_pinned_posts FOR SELECT TO authenticated USING (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_profile_pinned_posts_insert ON public.profile_pinned_posts FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_profile_pinned_posts_update ON public.profile_pinned_posts FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid()))
WITH CHECK (user_id = (SELECT auth.uid()));
CREATE POLICY sec07_profile_pinned_posts_delete ON public.profile_pinned_posts FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()));

\ir ../../supabase/migrations/20261218162322_enforce_active_account_settings_and_notifications.sql

INSERT INTO public.profiles VALUES
 ('00000000-0000-0000-0000-000000000001','active'),
 ('00000000-0000-0000-0000-000000000002','active');

-- Seed existing records as the server, including notifications whose
-- creation and deletion are not permitted to authenticated recipients.
INSERT INTO public.notification_preferences VALUES
 (1,'00000000-0000-0000-0000-000000000001','own'),
 (2,'00000000-0000-0000-0000-000000000002','foreign');
INSERT INTO public.notifications VALUES
 (1,'00000000-0000-0000-0000-000000000001','own'),
 (2,'00000000-0000-0000-0000-000000000002','foreign');
INSERT INTO public.user_settings VALUES
 (1,'00000000-0000-0000-0000-000000000001','own'),
 (2,'00000000-0000-0000-0000-000000000002','foreign');
INSERT INTO public.push_subscriptions VALUES
 (1,'00000000-0000-0000-0000-000000000001','own'),
 (2,'00000000-0000-0000-0000-000000000002','foreign');
INSERT INTO public.profile_pinned_posts VALUES
 (1,'00000000-0000-0000-0000-000000000001','own'),
 (2,'00000000-0000-0000-0000-000000000002','foreign');
SELECT set_config('request.jwt.claim.sub','00000000-0000-0000-0000-000000000001',false);

SET ROLE authenticated;
DO $active$
DECLARE target text; n integer;
BEGIN
  FOREACH target IN ARRAY ARRAY['notification_preferences','notifications','user_settings','push_subscriptions','profile_pinned_posts'] LOOP
    EXECUTE format('UPDATE public.%I SET payload=%L WHERE id=1',target,'active update');
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>1 THEN RAISE EXCEPTION 'active update blocked: %',target; END IF;
    EXECUTE format('UPDATE public.%I SET payload=%L WHERE id=2',target,'foreign update');
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>0 THEN RAISE EXCEPTION 'foreign update permitted: %',target; END IF;
    EXECUTE format('DELETE FROM public.%I WHERE id=2',target);
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>0 THEN RAISE EXCEPTION 'foreign delete permitted: %',target; END IF;
    IF target <> 'notifications' THEN
      EXECUTE format('INSERT INTO public.%I VALUES (3,auth.uid(),%L)',target,'active insert');
      EXECUTE format('INSERT INTO public.%I VALUES (3,auth.uid(),%L) ON CONFLICT (id) DO UPDATE SET payload=EXCLUDED.payload',target,'active upsert');
    END IF;
    BEGIN
      EXECUTE format('INSERT INTO public.%I VALUES (4,%L::uuid,%L)',target,'00000000-0000-0000-0000-000000000002','foreign insert');
      RAISE EXCEPTION 'foreign insert permitted: %',target;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;
  BEGIN
    INSERT INTO public.notifications VALUES (3,auth.uid(),'forged');
    RAISE EXCEPTION 'notification creation was widened';
  EXCEPTION WHEN insufficient_privilege THEN NULL; END;
  DELETE FROM public.notifications WHERE id=1;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>0 THEN RAISE EXCEPTION 'notification deletion was widened'; END IF;
  DELETE FROM public.profile_pinned_posts WHERE id=3;
  GET DIAGNOSTICS n=ROW_COUNT;
  IF n<>1 THEN RAISE EXCEPTION 'active pin removal denied'; END IF;
END
$active$;
RESET ROLE;

-- Reuse the same JWT subject through account status changes; neither
-- stale tokens nor a missing profile may bypass the new policy.
DO $states$
DECLARE target text; state text; n integer;
BEGIN
  FOREACH state IN ARRAY ARRAY['disabled','deleted','missing'] LOOP
    IF state='missing' THEN
      DELETE FROM public.profiles WHERE id='00000000-0000-0000-0000-000000000001';
    ELSE
      UPDATE public.profiles SET account_status=state WHERE id='00000000-0000-0000-0000-000000000001';
    END IF;
    -- Seed one revocable subscription for each status using the server.
    INSERT INTO public.push_subscriptions VALUES (10,'00000000-0000-0000-0000-000000000001','unsubscribe');
    SET LOCAL ROLE authenticated;
    FOREACH target IN ARRAY ARRAY['notification_preferences','notifications','user_settings','push_subscriptions','profile_pinned_posts'] LOOP
      EXECUTE format('SELECT count(*) FROM public.%I WHERE id=1',target) INTO n;
      IF n<>1 THEN RAISE EXCEPTION 'existing own read changed: % / %',target,state; END IF;
      EXECUTE format('UPDATE public.%I SET payload=%L WHERE id=1',target,'denied');
      GET DIAGNOSTICS n=ROW_COUNT;
      IF n<>0 THEN RAISE EXCEPTION 'inactive update allowed: % / %',target,state; END IF;
      BEGIN
        EXECUTE format('INSERT INTO public.%I VALUES (5,auth.uid(),%L)',target,'denied');
        RAISE EXCEPTION 'inactive insert allowed: % / %',target,state;
      EXCEPTION WHEN insufficient_privilege THEN NULL; END;
      IF target <> 'notifications' THEN
        BEGIN
          EXECUTE format('INSERT INTO public.%I VALUES (1,auth.uid(),%L) ON CONFLICT (id) DO UPDATE SET payload=EXCLUDED.payload',target,'denied upsert');
          RAISE EXCEPTION 'inactive upsert allowed: % / %',target,state;
        EXCEPTION WHEN insufficient_privilege THEN NULL; END;
      END IF;
    END LOOP;
    DELETE FROM public.profile_pinned_posts WHERE id=1;
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>0 THEN RAISE EXCEPTION 'inactive pin deletion allowed: %',state; END IF;
    -- Unsubscribe remains permitted for one's own subscription, never another's.
    DELETE FROM public.push_subscriptions WHERE id=10;
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>1 THEN RAISE EXCEPTION 'unsubscribe denied: %',state; END IF;
    DELETE FROM public.push_subscriptions WHERE id=2;
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>0 THEN RAISE EXCEPTION 'foreign unsubscribe allowed: %',state; END IF;
    RESET ROLE;
  END LOOP;
END
$states$;

-- System notification delivery still has its existing service-role path.
SET ROLE service_role;
INSERT INTO public.notifications VALUES (20,'00000000-0000-0000-0000-000000000001','server delivery');
RESET ROLE;

INSERT INTO public.profiles VALUES ('00000000-0000-0000-0000-000000000001','active');
SET ROLE authenticated;
DO $restored$
DECLARE target text; n integer;
BEGIN
  FOREACH target IN ARRAY ARRAY['notification_preferences','notifications','user_settings','push_subscriptions','profile_pinned_posts'] LOOP
    EXECUTE format('UPDATE public.%I SET payload=%L WHERE id=1',target,'restored');
    GET DIAGNOSTICS n=ROW_COUNT;
    IF n<>1 THEN RAISE EXCEPTION 'reactivated update denied: %',target; END IF;
  END LOOP;
END
$restored$;
RESET ROLE;

DROP TABLE public.notification_preferences, public.notifications, public.user_settings, public.push_subscriptions, public.profile_pinned_posts;
DROP TABLE public.reposts, public.post_reactions, public.post_media, public.comments, public.posts, public.profiles CASCADE;
DROP FUNCTION private.agore_current_user_is_active();

\echo 'SEC-07 active account settings and notification policy tests passed'
