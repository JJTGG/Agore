-- SEC-15: apply social graph visibility before paging/counting.
-- Profile rows remain available for unblock management; this view is the
-- viewer-scoped public social surface including the viewer's own profile.
CREATE VIEW public.agore_visible_social_profiles
WITH (security_invoker=true, security_barrier=true) AS
SELECT id,display_name,username,bio,avatar_path,created_at,account_status
FROM public.profiles
WHERE account_status='active'
  AND private.agore_social_target_unblocked(id);
REVOKE ALL ON public.agore_visible_social_profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.agore_visible_social_profiles TO authenticated;

CREATE POLICY follows_select_visible_endpoints
ON public.follows AS RESTRICTIVE FOR SELECT TO authenticated
USING (
  private.agore_social_target_unblocked(follower_id)
  AND private.agore_social_target_unblocked(following_id)
  AND EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=follows.follower_id AND p.account_status='active')
  AND EXISTS (SELECT 1 FROM public.profiles p WHERE p.id=follows.following_id AND p.account_status='active')
);
