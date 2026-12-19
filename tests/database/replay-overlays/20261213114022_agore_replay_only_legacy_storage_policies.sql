-- DISPOSABLE REPLAY ONLY; never apply to a linked project.
-- Reconstructed from the existing V0 production Storage policy catalog.
-- The bulk-sign policy uses its known final V0 definition; historical
-- pre-ALTER text is unavailable. Reapplying that ALTER is idempotent here.
BEGIN;
SET LOCAL search_path TO public, pg_catalog;
CREATE POLICY agore_avatars_delete_own ON storage.objects AS PERMISSIVE FOR DELETE TO authenticated
USING (((bucket_id = 'avatars'::text) AND (owner_id = ( SELECT (auth.uid())::text AS uid))))
;

CREATE POLICY agore_avatars_insert_own ON storage.objects AS PERMISSIVE FOR INSERT TO authenticated
WITH CHECK (((bucket_id = 'avatars'::text) AND (owner_id = ( SELECT (auth.uid())::text AS uid))))
;

CREATE POLICY agore_avatars_select_owner ON storage.objects AS PERMISSIVE FOR SELECT TO authenticated
USING (((bucket_id = 'avatars'::text) AND (owner_id = ( SELECT (auth.uid())::text AS uid))))
;

CREATE POLICY agore_avatars_update_own ON storage.objects AS PERMISSIVE FOR UPDATE TO authenticated
USING (((bucket_id = 'avatars'::text) AND (owner_id = ( SELECT (auth.uid())::text AS uid))))
WITH CHECK (((bucket_id = 'avatars'::text) AND (owner_id = ( SELECT (auth.uid())::text AS uid))))
;

CREATE POLICY agore_group_media_delete_admin ON storage.objects AS PERMISSIVE FOR DELETE TO authenticated
USING (((bucket_id = 'group-media'::text) AND (EXISTS ( SELECT 1
   FROM (conversation_members cm
     JOIN conversations c ON ((c.id = cm.conversation_id)))
  WHERE (((cm.conversation_id)::text = (storage.foldername(objects.name))[1]) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.role = 'admin'::text) AND (cm.left_at IS NULL) AND (c.type = 'group'::text))))))
;

CREATE POLICY agore_group_media_insert_admin ON storage.objects AS PERMISSIVE FOR INSERT TO authenticated
WITH CHECK (((bucket_id = 'group-media'::text) AND (EXISTS ( SELECT 1
   FROM (conversation_members cm
     JOIN conversations c ON ((c.id = cm.conversation_id)))
  WHERE (((cm.conversation_id)::text = (storage.foldername(objects.name))[1]) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.role = 'admin'::text) AND (cm.left_at IS NULL) AND (c.type = 'group'::text))))))
;

CREATE POLICY agore_group_media_select_member ON storage.objects AS PERMISSIVE FOR SELECT TO authenticated
USING (((bucket_id = 'group-media'::text) AND storage.allow_any_operation(ARRAY['object.get_authenticated'::text, 'object.get_authenticated_info'::text, 'storage.object.sign'::text]) AND (EXISTS ( SELECT 1
   FROM (conversation_members cm
     JOIN conversations c ON ((c.id = cm.conversation_id)))
  WHERE (((cm.conversation_id)::text = (storage.foldername(objects.name))[1]) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.left_at IS NULL) AND (c.type = 'group'::text))))))
;

CREATE POLICY agore_group_media_update_admin ON storage.objects AS PERMISSIVE FOR UPDATE TO authenticated
USING (((bucket_id = 'group-media'::text) AND (EXISTS ( SELECT 1
   FROM (conversation_members cm
     JOIN conversations c ON ((c.id = cm.conversation_id)))
  WHERE (((cm.conversation_id)::text = (storage.foldername(objects.name))[1]) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.role = 'admin'::text) AND (cm.left_at IS NULL) AND (c.type = 'group'::text))))))
WITH CHECK (((bucket_id = 'group-media'::text) AND (EXISTS ( SELECT 1
   FROM (conversation_members cm
     JOIN conversations c ON ((c.id = cm.conversation_id)))
  WHERE (((cm.conversation_id)::text = (storage.foldername(objects.name))[1]) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.role = 'admin'::text) AND (cm.left_at IS NULL) AND (c.type = 'group'::text))))))
;

CREATE POLICY agore_message_media_delete_sender ON storage.objects AS PERMISSIVE FOR DELETE TO authenticated
USING (((bucket_id = 'message-media'::text) AND (EXISTS ( SELECT 1
   FROM (messages m
     JOIN conversation_members cm ON ((cm.conversation_id = m.conversation_id)))
  WHERE (((m.id)::text = (storage.foldername(objects.name))[1]) AND (m.deleted_at IS NULL) AND (m.sender_id = ( SELECT auth.uid() AS uid)) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.left_at IS NULL) AND (NOT private.agore_direct_conversation_blocked(m.conversation_id, ( SELECT auth.uid() AS uid))))))))
;

CREATE POLICY agore_message_media_insert_sender ON storage.objects AS PERMISSIVE FOR INSERT TO authenticated
WITH CHECK (((bucket_id = 'message-media'::text) AND (EXISTS ( SELECT 1
   FROM (messages m
     JOIN conversation_members cm ON ((cm.conversation_id = m.conversation_id)))
  WHERE (((m.id)::text = (storage.foldername(objects.name))[1]) AND (m.deleted_at IS NULL) AND (m.sender_id = ( SELECT auth.uid() AS uid)) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.left_at IS NULL) AND (NOT private.agore_direct_conversation_blocked(m.conversation_id, ( SELECT auth.uid() AS uid))))))))
;

CREATE POLICY agore_message_media_select_member ON storage.objects AS PERMISSIVE FOR SELECT TO authenticated
USING (((bucket_id = 'message-media'::text) AND storage.allow_any_operation(ARRAY['object.get_authenticated'::text, 'object.get_authenticated_info'::text, 'storage.object.sign'::text, 'storage.object.sign_many'::text]) AND (EXISTS ( SELECT 1
   FROM (messages m
     JOIN conversation_members cm ON ((cm.conversation_id = m.conversation_id)))
  WHERE (((m.id)::text = (storage.foldername(objects.name))[1]) AND (m.deleted_at IS NULL) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.left_at IS NULL) AND (NOT private.agore_direct_conversation_blocked(m.conversation_id, ( SELECT auth.uid() AS uid))))))))
;

CREATE POLICY agore_message_media_update_sender ON storage.objects AS PERMISSIVE FOR UPDATE TO authenticated
USING (((bucket_id = 'message-media'::text) AND (EXISTS ( SELECT 1
   FROM (messages m
     JOIN conversation_members cm ON ((cm.conversation_id = m.conversation_id)))
  WHERE (((m.id)::text = (storage.foldername(objects.name))[1]) AND (m.deleted_at IS NULL) AND (m.sender_id = ( SELECT auth.uid() AS uid)) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.left_at IS NULL) AND (NOT private.agore_direct_conversation_blocked(m.conversation_id, ( SELECT auth.uid() AS uid))))))))
WITH CHECK (((bucket_id = 'message-media'::text) AND (EXISTS ( SELECT 1
   FROM (messages m
     JOIN conversation_members cm ON ((cm.conversation_id = m.conversation_id)))
  WHERE (((m.id)::text = (storage.foldername(objects.name))[1]) AND (m.deleted_at IS NULL) AND (m.sender_id = ( SELECT auth.uid() AS uid)) AND (cm.user_id = ( SELECT auth.uid() AS uid)) AND (cm.left_at IS NULL) AND (NOT private.agore_direct_conversation_blocked(m.conversation_id, ( SELECT auth.uid() AS uid))))))))
;

CREATE POLICY agore_post_media_delete_author ON storage.objects AS PERMISSIVE FOR DELETE TO authenticated
USING (((bucket_id = 'post-media'::text) AND (EXISTS ( SELECT 1
   FROM posts p
  WHERE (((p.id)::text = (storage.foldername(objects.name))[1]) AND (p.author_id = ( SELECT auth.uid() AS uid)) AND (p.deleted_at IS NULL))))))
;

CREATE POLICY agore_post_media_insert_author ON storage.objects AS PERMISSIVE FOR INSERT TO authenticated
WITH CHECK (((bucket_id = 'post-media'::text) AND (EXISTS ( SELECT 1
   FROM posts p
  WHERE (((p.id)::text = (storage.foldername(objects.name))[1]) AND (p.author_id = ( SELECT auth.uid() AS uid)) AND (p.deleted_at IS NULL))))))
;

CREATE POLICY agore_post_media_select_viewable ON storage.objects AS PERMISSIVE FOR SELECT TO authenticated
USING (((bucket_id = 'post-media'::text) AND storage.allow_any_operation(ARRAY['object.get_authenticated'::text, 'object.get_authenticated_info'::text, 'storage.object.get_signed'::text, 'storage.object.sign'::text]) AND (EXISTS ( SELECT 1
   FROM posts p
  WHERE (((p.id)::text = (storage.foldername(objects.name))[1]) AND (p.deleted_at IS NULL) AND (NOT (EXISTS ( SELECT 1
           FROM blocks b
          WHERE (((b.blocker_id = ( SELECT auth.uid() AS uid)) AND (b.blocked_id = p.author_id)) OR ((b.blocker_id = p.author_id) AND (b.blocked_id = ( SELECT auth.uid() AS uid))))))))))))
;

CREATE POLICY agore_post_media_update_author ON storage.objects AS PERMISSIVE FOR UPDATE TO authenticated
USING (((bucket_id = 'post-media'::text) AND (EXISTS ( SELECT 1
   FROM posts p
  WHERE (((p.id)::text = (storage.foldername(objects.name))[1]) AND (p.author_id = ( SELECT auth.uid() AS uid)) AND (p.deleted_at IS NULL))))))
WITH CHECK (((bucket_id = 'post-media'::text) AND (EXISTS ( SELECT 1
   FROM posts p
  WHERE (((p.id)::text = (storage.foldername(objects.name))[1]) AND (p.author_id = ( SELECT auth.uid() AS uid)) AND (p.deleted_at IS NULL))))))
;
COMMIT;
