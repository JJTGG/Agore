-- Keep post/comment creation and content edits available to active users,
-- but require server-controlled deletion and prevent a raw post deletion
-- from cascading into comments and media metadata.
BEGIN;

REVOKE INSERT, UPDATE, DELETE ON TABLE public.posts, public.comments
FROM PUBLIC, anon, authenticated;

DO $revoke_columns$
DECLARE
  target record;
BEGIN
  FOR target IN
    SELECT c.relname, a.attname
    FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname IN ('posts', 'comments')
      AND a.attnum > 0 AND NOT a.attisdropped
  LOOP
    EXECUTE format(
      'REVOKE INSERT (%1$I), UPDATE (%1$I) ON TABLE public.%2$I FROM PUBLIC, anon, authenticated',
      target.attname, target.relname
    );
  END LOOP;
END;
$revoke_columns$;

-- Match the current authenticated API insert/edit payloads. Identifiers,
-- deletion timestamps, and creation timestamps remain server-owned.
GRANT INSERT (author_id, content), UPDATE (content, updated_at)
ON public.posts TO authenticated;
GRANT INSERT (post_id, author_id, parent_comment_id, content), UPDATE (content)
ON public.comments TO authenticated;

DROP POLICY IF EXISTS posts_delete_self ON public.posts;
-- SEC-05 recreated this permissive policy after V0 removed it.
DROP POLICY IF EXISTS comments_delete_self ON public.comments;

COMMIT;
