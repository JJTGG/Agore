-- SEC-14: Reproduce the existing HTTP rate limiter in source control and
-- make its accounting table inaccessible to API users. This is a NEW
-- corrective migration, not a reconstruction of an unrecorded original.
CREATE TABLE IF NOT EXISTS private.agore_rate_limits (
  user_id uuid NOT NULL,
  bucket text NOT NULL,
  window_started_at timestamptz NOT NULL,
  hits integer NOT NULL DEFAULT 0 CHECK (hits >= 0),
  PRIMARY KEY (user_id, bucket)
);
ALTER TABLE private.agore_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.agore_rate_limits FROM PUBLIC, anon, authenticated;
REVOKE ALL (user_id,bucket,window_started_at,hits) ON private.agore_rate_limits FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.agore_rate_limit(p_bucket text)
RETURNS TABLE(allowed boolean, limit_count integer, remaining integer, retry_after_seconds integer)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = pg_catalog
AS $function$
DECLARE
  v_user_id uuid := auth.uid();
  v_limit integer;
  v_window_seconds integer;
  v_now timestamptz := clock_timestamp();
  v_window_started_at timestamptz;
  v_hits integer;
BEGIN
  IF v_user_id IS NULL OR NOT private.agore_session_satisfies_mfa() THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE='42501';
  END IF;

  case p_bucket
        when 'search' then
          v_limit := 30;
          v_window_seconds := 60;
        when 'user_search' then
          v_limit := 30;
          v_window_seconds := 60;
        when 'post_create' then
          v_limit := 10;
          v_window_seconds := 60;
        when 'comment_create' then
          v_limit := 30;
          v_window_seconds := 60;
        when 'post_reaction' then
          v_limit := 60;
          v_window_seconds := 60;
        when 'message_reaction' then
          v_limit := 60;
          v_window_seconds := 60;
        when 'repost' then
          v_limit := 20;
          v_window_seconds := 60;
        when 'relationship_change' then
          v_limit := 30;
          v_window_seconds := 60;
        when 'report_create' then
          v_limit := 10;
          v_window_seconds := 600;
        when 'message_write' then
          v_limit := 60;
          v_window_seconds := 60;
        when 'media_prepare' then
          v_limit := 20;
          v_window_seconds := 60;
        when 'voice_prepare' then
          v_limit := 10;
          v_window_seconds := 60;
        when 'conversation_create' then
          v_limit := 10;
          v_window_seconds := 600;
        when 'group_create' then
          v_limit := 5;
          v_window_seconds := 600;
        when 'member_change' then
          v_limit := 30;
          v_window_seconds := 60;
        when 'profile_write' then
          v_limit := 20;
          v_window_seconds := 60;
        when 'onboarding' then
          v_limit := 3;
          v_window_seconds := 3600;
        when 'generic_mutation' then
          v_limit := 60;
          v_window_seconds := 60;
        else
          raise exception using
            errcode = '22023',
            message = 'Unknown Agore rate-limit bucket.';
      end case;

  v_window_started_at := to_timestamp(floor(extract(epoch from v_now) / v_window_seconds) * v_window_seconds);
  INSERT INTO private.agore_rate_limits AS existing (user_id,bucket,window_started_at,hits)
  VALUES (v_user_id,p_bucket,v_window_started_at,1)
  ON CONFLICT (user_id,bucket) DO UPDATE
  SET window_started_at = GREATEST(existing.window_started_at,excluded.window_started_at),
      hits = CASE WHEN existing.window_started_at < excluded.window_started_at THEN 1
                  ELSE LEAST(existing.hits,v_limit) + 1 END
  RETURNING existing.window_started_at,existing.hits INTO v_window_started_at,v_hits;

  RETURN QUERY SELECT v_hits<=v_limit,v_limit,GREATEST(v_limit-v_hits,0),
    GREATEST(1,ceil(extract(epoch FROM (v_window_started_at + make_interval(secs=>v_window_seconds) - clock_timestamp())))::integer);
END
$function$;
REVOKE ALL ON FUNCTION public.agore_rate_limit(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.agore_rate_limit(text) TO authenticated;
