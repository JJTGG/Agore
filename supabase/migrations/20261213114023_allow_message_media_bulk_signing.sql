-- Restore the production-applied bulk signing policy change to source control.
-- Migration version 20261213114023 is already recorded in production.
-- This file is being committed for repository/migration-history reconciliation;
-- do not manually reapply it to the production database.

ALTER POLICY agore_message_media_select_member
ON storage.objects
USING (
  bucket_id = 'message-media'
  AND storage.allow_any_operation(
    ARRAY[
      'object.get_authenticated',
      'object.get_authenticated_info',
      'storage.object.sign',
      'storage.object.sign_many'
    ]
  )
  AND EXISTS (
    SELECT 1
    FROM public.messages AS m
    JOIN public.conversation_members AS cm
      ON cm.conversation_id = m.conversation_id
    WHERE m.id::text = (storage.foldername(objects.name))[1]
      AND m.deleted_at IS NULL
      AND cm.user_id = (SELECT auth.uid())
      AND cm.left_at IS NULL
      AND NOT private.agore_direct_conversation_blocked(
        m.conversation_id,
        (SELECT auth.uid())
      )
  )
);
