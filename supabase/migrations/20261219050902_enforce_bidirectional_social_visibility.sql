-- SEC-11: block visibility must not depend on the caller's ability to read
-- the other user's block records. Keep the existing blocks SELECT policy private.
CREATE OR REPLACE FUNCTION private.agore_social_target_unblocked(p_target_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
  SELECT auth.uid() IS NOT NULL AND p_target_id IS NOT NULL
    AND NOT EXISTS (
      SELECT 1 FROM public.blocks b
      WHERE (b.blocker_id = auth.uid() AND b.blocked_id = p_target_id)
         OR (b.blocked_id = auth.uid() AND b.blocker_id = p_target_id)
    );
$function$;
REVOKE ALL ON FUNCTION private.agore_social_target_unblocked(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.agore_social_target_unblocked(uuid) TO authenticated;

-- These restrictive policies compose with existing author/status/deletion
-- and parent visibility policies, rather than widening any access.
CREATE POLICY posts_select_bidirectional_block_guard
ON public.posts AS RESTRICTIVE FOR SELECT TO authenticated
USING (private.agore_social_target_unblocked(author_id));

CREATE POLICY comments_select_bidirectional_block_guard
ON public.comments AS RESTRICTIVE FOR SELECT TO authenticated
USING (private.agore_social_target_unblocked(author_id));

CREATE POLICY reposts_select_bidirectional_block_guard
ON public.reposts AS RESTRICTIVE FOR SELECT TO authenticated
USING (private.agore_social_target_unblocked(user_id));

CREATE POLICY post_reactions_select_bidirectional_block_guard
ON public.post_reactions AS RESTRICTIVE FOR SELECT TO authenticated
USING (private.agore_social_target_unblocked(user_id));

-- Parent RLS now also applies the bidirectional check to post/comment media,
-- interaction summaries, and report target checks. Keep normal profile reads
-- unchanged (including blocked-account management); discovery has its own view.
CREATE VIEW public.agore_discoverable_profiles
WITH (security_invoker = true, security_barrier = true)
AS
SELECT id, display_name, username, bio, avatar_path, created_at
FROM public.profiles
WHERE account_status = 'active'
  AND id <> auth.uid()
  AND private.agore_social_target_unblocked(id);
REVOKE ALL ON public.agore_discoverable_profiles FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.agore_discoverable_profiles TO authenticated;
