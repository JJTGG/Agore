-- Extend SEC-05 active-account enforcement to authenticated messaging and media writes.
-- Restrictive policies compose with existing permissive policies using AND.
-- They do not grant access, replace membership/ownership checks, gate reads,
-- or change service-role/RPC behavior.
BEGIN;

CREATE POLICY agore_messages_active_insert ON public.messages
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_messages_active_update ON public.messages
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_messages_active_delete ON public.messages
AS RESTRICTIVE FOR DELETE TO authenticated
USING ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_message_media_active_insert ON public.message_media
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_message_media_active_update ON public.message_media
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_message_media_active_delete ON public.message_media
AS RESTRICTIVE FOR DELETE TO authenticated
USING ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_message_reactions_active_insert ON public.message_reactions
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_message_reactions_active_update ON public.message_reactions
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_message_reactions_active_delete ON public.message_reactions
AS RESTRICTIVE FOR DELETE TO authenticated
USING ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_comment_media_active_insert ON public.comment_media
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_comment_media_active_update ON public.comment_media
AS RESTRICTIVE FOR UPDATE TO authenticated
USING ((SELECT private.agore_current_user_is_active()))
WITH CHECK ((SELECT private.agore_current_user_is_active()));

CREATE POLICY agore_comment_media_active_delete ON public.comment_media
AS RESTRICTIVE FOR DELETE TO authenticated
USING ((SELECT private.agore_current_user_is_active()));

-- Scope Storage to Agoré's verified application buckets. Keep all current
-- bucket-specific authorization and read/signing policies intact. Both sides
-- of an UPDATE are checked to prevent moving an object into/out of scope.
CREATE POLICY agore_storage_active_insert ON storage.objects
AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (
  bucket_id NOT IN ('avatars', 'post-media', 'message-media', 'group-media', 'comment-media')
  OR (SELECT private.agore_current_user_is_active())
);

CREATE POLICY agore_storage_active_update ON storage.objects
AS RESTRICTIVE FOR UPDATE TO authenticated
USING (
  bucket_id NOT IN ('avatars', 'post-media', 'message-media', 'group-media', 'comment-media')
  OR (SELECT private.agore_current_user_is_active())
)
WITH CHECK (
  bucket_id NOT IN ('avatars', 'post-media', 'message-media', 'group-media', 'comment-media')
  OR (SELECT private.agore_current_user_is_active())
);

CREATE POLICY agore_storage_active_delete ON storage.objects
AS RESTRICTIVE FOR DELETE TO authenticated
USING (
  bucket_id NOT IN ('avatars', 'post-media', 'message-media', 'group-media', 'comment-media')
  OR (SELECT private.agore_current_user_is_active())
);

COMMIT;
