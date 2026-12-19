-- SEC-12: interaction writes require an actually visible target.
-- Existing owner and active-account policies remain in force.
CREATE POLICY comments_insert_visible_post
ON public.comments AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (EXISTS (SELECT 1 FROM public.posts p WHERE p.id=comments.post_id AND p.deleted_at IS NULL));

CREATE POLICY post_reactions_insert_visible_post
ON public.post_reactions AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (EXISTS (SELECT 1 FROM public.posts p WHERE p.id=post_reactions.post_id AND p.deleted_at IS NULL));

CREATE POLICY post_reactions_update_visible_post
ON public.post_reactions AS RESTRICTIVE FOR UPDATE TO authenticated
USING (EXISTS (SELECT 1 FROM public.posts p WHERE p.id=post_reactions.post_id AND p.deleted_at IS NULL))
WITH CHECK (EXISTS (SELECT 1 FROM public.posts p WHERE p.id=post_reactions.post_id AND p.deleted_at IS NULL));

CREATE POLICY reposts_insert_visible_post
ON public.reposts AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (EXISTS (SELECT 1 FROM public.posts p WHERE p.id=reposts.post_id AND p.deleted_at IS NULL));

-- Preserve the existing PostgREST upsert contract while preventing forged
-- activity timestamps or retargeted interactions.
REVOKE INSERT, UPDATE ON public.post_reactions, public.reposts FROM PUBLIC, anon, authenticated;
DO $columns$
DECLARE target record;
BEGIN
  FOR target IN SELECT c.relname,a.attname FROM pg_catalog.pg_attribute a
    JOIN pg_catalog.pg_class c ON c.oid=a.attrelid
    JOIN pg_catalog.pg_namespace n ON n.oid=c.relnamespace
    WHERE n.nspname='public' AND c.relname IN ('post_reactions','reposts')
      AND a.attnum>0 AND NOT a.attisdropped
  LOOP
    EXECUTE format('REVOKE INSERT (%1$I), UPDATE (%1$I) ON public.%2$I FROM PUBLIC, anon, authenticated',target.attname,target.relname);
  END LOOP;
END
$columns$;
GRANT INSERT (post_id,user_id,reaction_type), UPDATE (post_id,user_id,reaction_type)
ON public.post_reactions TO authenticated;
GRANT INSERT (post_id,user_id) ON public.reposts TO authenticated;

CREATE FUNCTION private.agore_preserve_reaction_identity()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path=pg_catalog
AS $function$
BEGIN
  IF NEW.post_id IS DISTINCT FROM OLD.post_id OR NEW.user_id IS DISTINCT FROM OLD.user_id
     OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
    RAISE EXCEPTION 'Reaction identity and creation time cannot be changed' USING ERRCODE='42501';
  END IF;
  RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION private.agore_preserve_reaction_identity() FROM PUBLIC, anon, authenticated;
CREATE TRIGGER agore_preserve_reaction_identity BEFORE UPDATE ON public.post_reactions
FOR EACH ROW EXECUTE FUNCTION private.agore_preserve_reaction_identity();

-- One invoker-rights query selects feed activities under the existing RLS.
-- A total order (timestamp, kind, activity UUID) preserves timestamp precision
-- and avoids offset drift. The following feed does not materialize follow IDs.
CREATE FUNCTION public.agore_feed_activity_page(
  p_feed text, p_limit integer DEFAULT 20,
  p_after_at timestamptz DEFAULT NULL, p_after_kind text DEFAULT NULL,
  p_after_id uuid DEFAULT NULL
)
RETURNS TABLE (post_id uuid, activity_id uuid, kind text, feed_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog
AS $function$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501';
  END IF;
  IF p_feed IS NULL OR p_feed NOT IN ('for-you','following','likes')
    OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 50
    OR (num_nonnulls(p_after_at,p_after_kind,p_after_id) NOT IN (0,3))
    OR (p_after_kind IS NOT NULL AND
        ((p_feed='likes' AND p_after_kind<>'like') OR
         (p_feed<>'likes' AND p_after_kind NOT IN ('original','repost'))))
  THEN RAISE EXCEPTION 'Invalid feed cursor or parameters' USING ERRCODE='22023'; END IF;
  RETURN QUERY
  WITH activities AS (
    SELECT p.id AS source_id,p.id AS event_id,'original'::text AS event_kind,p.created_at AS event_at
    FROM public.posts p
    WHERE p_feed IN ('for-you','following') AND p.deleted_at IS NULL
      AND (p_feed='for-you' OR EXISTS(SELECT 1 FROM public.follows f WHERE f.follower_id=auth.uid() AND f.following_id=p.author_id))
    UNION ALL
    SELECT r.post_id,r.id,'repost'::text,r.created_at
    FROM public.reposts r JOIN public.posts p ON p.id=r.post_id AND p.deleted_at IS NULL
    JOIN public.profiles actor ON actor.id=r.user_id AND actor.account_status='active'
    WHERE p_feed IN ('for-you','following')
      AND (p_feed='for-you' OR EXISTS(SELECT 1 FROM public.follows f WHERE f.follower_id=auth.uid() AND f.following_id=r.user_id))
    UNION ALL
    SELECT r.post_id,r.post_id,'like'::text,r.created_at
    FROM public.post_reactions r JOIN public.posts p ON p.id=r.post_id AND p.deleted_at IS NULL
    WHERE p_feed='likes' AND r.user_id=auth.uid() AND r.reaction_type='like'
  )
  SELECT a.source_id,a.event_id,a.event_kind,a.event_at FROM activities a
  WHERE p_after_at IS NULL OR (a.event_at,a.event_kind,a.event_id)<(p_after_at,p_after_kind,p_after_id)
  ORDER BY a.event_at DESC,a.event_kind DESC,a.event_id DESC LIMIT p_limit+1;
END
$function$;
REVOKE ALL ON FUNCTION public.agore_feed_activity_page(text,integer,timestamptz,text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_feed_activity_page(text,integer,timestamptz,text,uuid) TO authenticated;
