-- Enforce active-account status at the database boundary for direct social writes.
-- API middleware remains an additional control; it is not a substitute for RLS.
BEGIN;

-- This invoker-rights helper checks only the current JWT subject. The profile
-- owner SELECT policy permits a user to see their own status without exposing
-- inactive profiles to other users.
CREATE OR REPLACE FUNCTION private.agore_current_user_is_active()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = pg_catalog
AS $function$
  SELECT EXISTS (
    SELECT 1
    FROM public.profiles AS profile
    WHERE profile.id = auth.uid()
      AND profile.account_status = 'active'
  );
$function$;

REVOKE ALL ON FUNCTION private.agore_current_user_is_active() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION private.agore_current_user_is_active() TO authenticated;

DROP POLICY IF EXISTS posts_insert_self ON public.posts;
CREATE POLICY posts_insert_self ON public.posts FOR INSERT TO authenticated
WITH CHECK (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS posts_update_self ON public.posts;
CREATE POLICY posts_update_self ON public.posts FOR UPDATE TO authenticated
USING (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active())
WITH CHECK (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS posts_delete_self ON public.posts;
CREATE POLICY posts_delete_self ON public.posts FOR DELETE TO authenticated
USING (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS comments_insert_self ON public.comments;
CREATE POLICY comments_insert_self ON public.comments FOR INSERT TO authenticated
WITH CHECK (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS comments_update_self ON public.comments;
CREATE POLICY comments_update_self ON public.comments FOR UPDATE TO authenticated
USING (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active())
WITH CHECK (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS comments_delete_self ON public.comments;
CREATE POLICY comments_delete_self ON public.comments FOR DELETE TO authenticated
USING (author_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS post_media_insert_own_post ON public.post_media;
CREATE POLICY post_media_insert_own_post ON public.post_media FOR INSERT TO authenticated
WITH CHECK (
  private.agore_current_user_is_active()
  AND EXISTS (SELECT 1 FROM public.posts AS post
              WHERE post.id = post_media.post_id
                AND post.author_id = (SELECT auth.uid()))
);

DROP POLICY IF EXISTS post_media_update_own_post ON public.post_media;
CREATE POLICY post_media_update_own_post ON public.post_media FOR UPDATE TO authenticated
USING (
  private.agore_current_user_is_active()
  AND EXISTS (SELECT 1 FROM public.posts AS post
              WHERE post.id = post_media.post_id
                AND post.author_id = (SELECT auth.uid()))
)
WITH CHECK (
  private.agore_current_user_is_active()
  AND EXISTS (SELECT 1 FROM public.posts AS post
              WHERE post.id = post_media.post_id
                AND post.author_id = (SELECT auth.uid()))
);

DROP POLICY IF EXISTS post_media_delete_own_post ON public.post_media;
CREATE POLICY post_media_delete_own_post ON public.post_media FOR DELETE TO authenticated
USING (
  private.agore_current_user_is_active()
  AND EXISTS (SELECT 1 FROM public.posts AS post
              WHERE post.id = post_media.post_id
                AND post.author_id = (SELECT auth.uid()))
);

DROP POLICY IF EXISTS post_reactions_insert_self ON public.post_reactions;
CREATE POLICY post_reactions_insert_self ON public.post_reactions FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS post_reactions_update_self ON public.post_reactions;
CREATE POLICY post_reactions_update_self ON public.post_reactions FOR UPDATE TO authenticated
USING (user_id = (SELECT auth.uid()) AND private.agore_current_user_is_active())
WITH CHECK (user_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS post_reactions_delete_self ON public.post_reactions;
CREATE POLICY post_reactions_delete_self ON public.post_reactions FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS reposts_insert_self ON public.reposts;
CREATE POLICY reposts_insert_self ON public.reposts FOR INSERT TO authenticated
WITH CHECK (user_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

DROP POLICY IF EXISTS reposts_delete_self ON public.reposts;
CREATE POLICY reposts_delete_self ON public.reposts FOR DELETE TO authenticated
USING (user_id = (SELECT auth.uid()) AND private.agore_current_user_is_active());

COMMIT;
