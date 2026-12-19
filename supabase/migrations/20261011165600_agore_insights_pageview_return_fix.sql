
create or replace function public.agore_analytics_record_pageview(
  p_pageview_id uuid,
  p_visitor_id uuid,
  p_session_id uuid,
  p_user_id uuid,
  p_path text,
  p_referrer_host text,
  p_device_type text,
  p_country_code text
)
returns boolean
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_user_id uuid := null;
  v_recent_count bigint := 0;
begin
  if p_pageview_id is null
     or p_visitor_id is null
     or p_session_id is null
     or p_path is null
     or char_length(p_path) < 1
     or char_length(p_path) > 200
     or left(p_path, 1) <> '/'
     or position('?' in p_path) > 0
     or position('#' in p_path) > 0
  then
    raise exception 'Invalid analytics page-view payload'
      using errcode = '22023';
  end if;

  if p_referrer_host is null
     or char_length(p_referrer_host) < 1
     or char_length(p_referrer_host) > 253
     or p_referrer_host !~ '^[A-Za-z0-9.-]+$'
  then
    raise exception 'Invalid referrer host'
      using errcode = '22023';
  end if;

  if p_device_type is null
     or p_device_type not in ('mobile', 'tablet', 'desktop', 'unknown')
  then
    raise exception 'Invalid device type'
      using errcode = '22023';
  end if;

  if p_country_code is not null
     and p_country_code !~ '^[A-Z]{2}$'
  then
    p_country_code := null;
  end if;

  if exists (
    select 1
    from public.agore_analytics_pageviews existing
    where existing.pageview_id = p_pageview_id
  ) then
    return false;
  end if;

  select count(*)
    into v_recent_count
  from public.agore_analytics_pageviews existing
  where existing.visitor_id = p_visitor_id
    and existing.viewed_at > now() - interval '1 minute';

  if v_recent_count >= 90 then
    return false;
  end if;

  if p_user_id is not null and exists (
    select 1 from public.profiles profile
    where profile.id = p_user_id
      and profile.account_status = 'active'
  ) then
    v_user_id := p_user_id;
  end if;

  insert into public.agore_analytics_pageviews (
    pageview_id,
    visitor_id,
    session_id,
    user_id,
    path,
    referrer_host,
    device_type,
    country_code
  )
  values (
    p_pageview_id,
    p_visitor_id,
    p_session_id,
    v_user_id,
    p_path,
    lower(p_referrer_host),
    p_device_type,
    p_country_code
  )
  on conflict (pageview_id) do nothing;

  if not found then
    return false;
  end if;

  if random() < 0.01 then
    delete from public.agore_analytics_pageviews
    where viewed_at < now() - interval '180 days';
  end if;

  return true;
end;
$function$;

revoke all on function public.agore_analytics_record_pageview(uuid,uuid,uuid,uuid,text,text,text,text)
  from public, anon, authenticated;
grant execute on function public.agore_analytics_record_pageview(uuid,uuid,uuid,uuid,text,text,text,text)
  to service_role;
