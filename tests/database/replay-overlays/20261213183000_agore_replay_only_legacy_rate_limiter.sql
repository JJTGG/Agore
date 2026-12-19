-- DISPOSABLE REPLAY ONLY; never apply to a linked project.
-- Reconstruct the untracked pre-V1 limiter from the production catalog.
-- No production rate-limit rows are copied.
BEGIN;
CREATE TABLE private.agore_rate_limits (
 user_id uuid NOT NULL, bucket text NOT NULL,
 window_started_at timestamptz NOT NULL,
 hits integer NOT NULL DEFAULT 0 CHECK (hits >= 0),
 PRIMARY KEY(user_id,bucket)
);
ALTER TABLE private.agore_rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.agore_rate_limits FROM PUBLIC,anon,authenticated;
GRANT SELECT,INSERT,UPDATE ON private.agore_rate_limits TO authenticated;
CREATE POLICY agore_rate_limits_self ON private.agore_rate_limits
 FOR ALL TO authenticated USING ((SELECT auth.uid()) = user_id)
 WITH CHECK ((SELECT auth.uid()) = user_id);
CREATE OR REPLACE FUNCTION public.agore_rate_limit(p_bucket text)
 RETURNS TABLE(allowed boolean, limit_count integer, remaining integer, retry_after_seconds integer)
 LANGUAGE plpgsql
 SET search_path TO 'pg_catalog', 'public', 'private', 'auth'
AS $function$
    declare
      v_user_id uuid := auth.uid();
      v_limit integer;
      v_window_seconds integer;
      v_now timestamptz := clock_timestamp();
      v_window_started_at timestamptz;
      v_hits integer;
      v_retry_after integer;
    begin
      if v_user_id is null then
        raise exception using
          errcode = '42501',
          message = 'Authentication required.';
      end if;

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

      v_window_started_at :=
        to_timestamp(
          floor(
            extract(epoch from v_now) / v_window_seconds
          ) * v_window_seconds
        );

      insert into private.agore_rate_limits (
        user_id,
        bucket,
        window_started_at,
        hits
      )
      values (
        v_user_id,
        p_bucket,
        v_window_started_at,
        1
      )
      on conflict (user_id, bucket)
      do update
      set
        window_started_at = case
          when private.agore_rate_limits.window_started_at =
            excluded.window_started_at
          then
            private.agore_rate_limits.window_started_at
          else
            excluded.window_started_at
        end,
        hits = case
          when private.agore_rate_limits.window_started_at =
            excluded.window_started_at
          then
            private.agore_rate_limits.hits + 1
          else
            1
        end
      returning
        private.agore_rate_limits.window_started_at,
        private.agore_rate_limits.hits
      into
        v_window_started_at,
        v_hits;

      v_retry_after := greatest(
        1,
        ceil(
          extract(
            epoch from (
              v_window_started_at
              + make_interval(secs => v_window_seconds)
              - v_now
            )
          )
        )::integer
      );

      return query
      select
        v_hits <= v_limit,
        v_limit,
        greatest(v_limit - v_hits, 0),
        v_retry_after;
    end;
    $function$;
REVOKE ALL ON FUNCTION public.agore_rate_limit(text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.agore_rate_limit(text) TO service_role,authenticated;
COMMIT;
