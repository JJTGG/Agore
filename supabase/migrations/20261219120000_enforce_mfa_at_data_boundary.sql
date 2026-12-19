-- SEC-13: Close the direct PostgREST/Storage/Realtime MFA bypass.
-- The verified-factor lookup is limited to the JWT subject, never a caller-supplied user.
CREATE FUNCTION private.agore_session_satisfies_mfa()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
  SELECT auth.uid() IS NOT NULL
    AND CASE auth.jwt()->>'aal'
      WHEN 'aal2' THEN true
      WHEN 'aal1' THEN NOT EXISTS (
        SELECT 1 FROM auth.mfa_factors f
        WHERE f.user_id = auth.uid() AND f.status = 'verified'
      )
      ELSE false
    END;
$function$;
REVOKE ALL ON FUNCTION private.agore_session_satisfies_mfa() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.agore_session_satisfies_mfa() TO authenticated;

-- Keep existing permissive and restrictive policies. This is an additional
-- prerequisite, not a permission grant. Fail the migration if a listed
-- Agoré table is absent or does not have RLS enabled.
DO $policies$
DECLARE target text;
BEGIN
  FOREACH target IN ARRAY ARRAY[
    'public.profiles','public.posts','public.comments','public.post_media',
    'public.comment_media','public.post_reactions','public.reposts',
    'public.follows','public.blocks','public.profile_pinned_posts',
    'public.conversations','public.conversation_members','public.messages',
    'public.message_media','public.message_reactions','public.notifications',
    'public.notification_preferences','public.user_settings',
    'public.push_subscriptions','public.reports',
    'storage.objects','realtime.messages'
  ] LOOP
    IF NOT EXISTS (SELECT 1 FROM pg_class WHERE oid = to_regclass(target) AND relrowsecurity)
    THEN RAISE EXCEPTION 'Agore MFA policy target is missing or lacks RLS: %',target;
    END IF;
    EXECUTE format(
      'CREATE POLICY agore_require_session_mfa ON %s AS RESTRICTIVE FOR ALL TO authenticated USING ((SELECT private.agore_session_satisfies_mfa())) WITH CHECK ((SELECT private.agore_session_satisfies_mfa()))',
      to_regclass(target)
    );
  END LOOP;
END
$policies$;
