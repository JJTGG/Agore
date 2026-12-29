-- SEC-17: media metadata is a reference to an uploaded object, not a
-- caller-created alias to unrelated Storage paths. A post has ten unique
-- slots; a duplicate legacy slot/path must be reconciled before applying.
ALTER TABLE public.post_media ADD CONSTRAINT agore_post_media_write_shape
CHECK (
  sort_order BETWEEN 0 AND 9
  AND size_bytes BETWEEN 1 AND 15728640
  AND char_length(storage_path) BETWEEN 1 AND 500
  AND storage_path ~ ('^' || post_id::text || '/[^/]+$')
  AND char_length(mime_type) BETWEEN 1 AND 255
) NOT VALID;
CREATE UNIQUE INDEX agore_post_media_slot_uidx ON public.post_media(post_id,sort_order);
CREATE UNIQUE INDEX agore_post_media_path_uidx ON public.post_media(storage_path);

CREATE FUNCTION private.agore_validate_post_media_object()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path=pg_catalog
AS $function$
DECLARE uploaded jsonb;
BEGIN
  -- A BEFORE trigger runs before the table's WITH CHECK policy. Validate
  -- ownership and shape before looking up Storage to avoid an object-
  -- existence oracle for arbitrary paths or another account's post.
  IF current_setting('role',true) IN ('authenticated','anon') OR auth.uid() IS NOT NULL THEN
    IF auth.uid() IS NULL OR NOT private.agore_session_satisfies_mfa() OR NOT private.agore_current_user_is_active() OR NOT EXISTS (
      SELECT 1 FROM public.posts p WHERE p.id=NEW.post_id AND p.author_id=auth.uid() AND p.deleted_at IS NULL
    ) THEN RAISE EXCEPTION 'AGORE_POST_MEDIA_FORBIDDEN' USING ERRCODE='42501'; END IF;
  END IF;
  IF NEW.storage_path IS NULL OR NEW.storage_path !~ ('^' || NEW.post_id::text || '/[^/]+$') THEN
    RAISE EXCEPTION 'AGORE_POST_MEDIA_INVALID_PATH' USING ERRCODE='23514';
  END IF;
  SELECT o.metadata INTO uploaded
  FROM storage.objects o WHERE o.bucket_id='post-media' AND o.name=NEW.storage_path;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'AGORE_POST_MEDIA_OBJECT_MISSING' USING ERRCODE='23514';
  END IF;
  -- Storage metadata is provider-owned. Compare values when present;
  -- older stored objects without a size or MIME field remain compatible.
  IF (uploaded ? 'size' AND uploaded->>'size' IS DISTINCT FROM NEW.size_bytes::text)
     OR (uploaded ? 'mimetype' AND lower(uploaded->>'mimetype') IS DISTINCT FROM lower(NEW.mime_type))
  THEN RAISE EXCEPTION 'AGORE_POST_MEDIA_METADATA_MISMATCH' USING ERRCODE='23514';
  END IF;
  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION private.agore_validate_post_media_object() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER agore_validate_post_media_object BEFORE INSERT OR UPDATE ON public.post_media
FOR EACH ROW EXECUTE FUNCTION private.agore_validate_post_media_object();

-- The public post-composer API inserts these columns only. Cleanup is
-- performed by the owner-checked server post deletion route.
REVOKE INSERT, UPDATE, DELETE ON public.post_media,public.comment_media FROM PUBLIC,anon,authenticated;
DO $columns$
DECLARE target record;
BEGIN
 FOR target IN SELECT c.relname,a.attname FROM pg_attribute a JOIN pg_class c ON c.oid=a.attrelid JOIN pg_namespace n ON n.oid=c.relnamespace
  WHERE n.nspname='public' AND c.relname IN ('post_media','comment_media') AND a.attnum>0 AND NOT a.attisdropped
 LOOP
  EXECUTE format('REVOKE INSERT (%1$I), UPDATE (%1$I) ON public.%2$I FROM PUBLIC,anon,authenticated',target.attname,target.relname);
 END LOOP;
END
$columns$;
GRANT INSERT (post_id,storage_path,mime_type,size_bytes,width,height,sort_order) ON public.post_media TO authenticated;
-- Comment media is attached only by the server after validating the upload.
-- Do not grant a parallel user-client metadata write path.
