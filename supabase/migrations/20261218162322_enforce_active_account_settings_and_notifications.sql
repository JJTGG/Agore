-- Require current active-account status for authenticated settings and notification writes.
-- Restrictive policies preserve all existing ownership, visibility and pin eligibility rules.
-- Push subscription removal intentionally remains available to its owner even when inactive.
-- Reporting, service-role delivery, and existing read policies are not changed.
BEGIN;

CREATE POLICY agore_notification_preferences_active_insert ON public.notification_preferences
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_notification_preferences_active_update ON public.notification_preferences
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_notifications_active_update ON public.notifications
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_user_settings_active_insert ON public.user_settings
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_user_settings_active_update ON public.user_settings
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_push_subscriptions_active_insert ON public.push_subscriptions
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_push_subscriptions_active_update ON public.push_subscriptions
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_profile_pinned_posts_active_insert ON public.profile_pinned_posts
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_profile_pinned_posts_active_update ON public.profile_pinned_posts
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_profile_pinned_posts_active_delete ON public.profile_pinned_posts
AS RESTRICTIVE FOR DELETE TO authenticated
USING ((SELECT private.agore_current_user_is_active()));

COMMIT;
