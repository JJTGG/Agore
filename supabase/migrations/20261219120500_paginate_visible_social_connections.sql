-- SEC-18: stable viewer-scoped pagination for both sides of the social graph.
CREATE INDEX IF NOT EXISTS agore_follows_following_page_idx
ON public.follows(following_id,created_at DESC,follower_id DESC);
CREATE INDEX IF NOT EXISTS agore_follows_follower_page_idx
ON public.follows(follower_id,created_at DESC,following_id DESC);

CREATE FUNCTION public.agore_connection_page(
 p_target_id uuid,p_direction text,p_limit integer DEFAULT 50,
 p_after_at timestamptz DEFAULT NULL,p_after_id uuid DEFAULT NULL
)
RETURNS TABLE(id uuid,display_name text,username text,avatar_path text,created_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY INVOKER SET search_path=pg_catalog
AS $function$
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Authentication required' USING ERRCODE='42501'; END IF;
 IF p_target_id IS NULL OR p_direction IS NULL OR p_direction NOT IN ('followers','following')
    OR p_limit IS NULL OR p_limit NOT BETWEEN 1 AND 100
    OR num_nonnulls(p_after_at,p_after_id) NOT IN (0,2)
 THEN RAISE EXCEPTION 'Invalid connection parameters' USING ERRCODE='22023'; END IF;
 IF p_direction='followers' THEN
   RETURN QUERY SELECT v.id,v.display_name,v.username,v.avatar_path,f.created_at
   FROM public.follows f JOIN public.agore_visible_social_profiles v ON v.id=f.follower_id
   WHERE f.following_id=p_target_id AND (p_after_at IS NULL OR (f.created_at,f.follower_id)<(p_after_at,p_after_id))
   ORDER BY f.created_at DESC,f.follower_id DESC LIMIT p_limit+1;
 ELSE
   RETURN QUERY SELECT v.id,v.display_name,v.username,v.avatar_path,f.created_at
   FROM public.follows f JOIN public.agore_visible_social_profiles v ON v.id=f.following_id
   WHERE f.follower_id=p_target_id AND (p_after_at IS NULL OR (f.created_at,f.following_id)<(p_after_at,p_after_id))
   ORDER BY f.created_at DESC,f.following_id DESC LIMIT p_limit+1;
 END IF;
END
$function$;
REVOKE ALL ON FUNCTION public.agore_connection_page(uuid,text,integer,timestamptz,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.agore_connection_page(uuid,text,integer,timestamptz,uuid) TO authenticated;
