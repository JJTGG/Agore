-- DISPOSABLE REPLAY ONLY; never apply to a linked project.
-- Reconstructed from the 19 December 2026 production catalog. The
-- historical messaging migration refers to this untracked helper.
BEGIN;
GRANT USAGE ON SCHEMA private TO authenticated;
CREATE OR REPLACE FUNCTION private.is_conversation_member(p_conversation_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
      SELECT EXISTS (
        SELECT 1
        FROM public.conversation_members cm
        WHERE cm.conversation_id = p_conversation_id
          AND cm.user_id = (SELECT auth.uid())
          AND cm.left_at IS NULL
      );
    $function$;
REVOKE ALL ON FUNCTION private.is_conversation_member(uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.is_conversation_member(uuid) TO authenticated;
CREATE OR REPLACE FUNCTION private.agore_direct_conversation_blocked(p_conversation_id uuid, p_user_id uuid)
 RETURNS boolean
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
  select exists (
    select 1
    from public.conversations c
    join public.blocks b on (
      (b.blocker_id = c.direct_participant_a and b.blocked_id = c.direct_participant_b)
      or
      (b.blocker_id = c.direct_participant_b and b.blocked_id = c.direct_participant_a)
    )
    where c.id = p_conversation_id
      and c.type = 'direct'
      and c.direct_participant_a is not null
      and c.direct_participant_b is not null
      and (p_user_id = c.direct_participant_a or p_user_id = c.direct_participant_b)
  );
$function$;
REVOKE ALL ON FUNCTION private.agore_direct_conversation_blocked(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION private.agore_direct_conversation_blocked(uuid,uuid) TO authenticated;
CREATE OR REPLACE FUNCTION private.agore_reject_blocked_direct_interaction()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'private'
AS $function$
declare
  conversation_id_value uuid;
  actor_id_value uuid;
begin
  if tg_table_name = 'conversations' then
    if new.type = 'direct'
       and new.direct_participant_a is not null
       and new.direct_participant_b is not null
       and exists (
         select 1
         from public.blocks b
         where
           (
             b.blocker_id = new.direct_participant_a
             and b.blocked_id = new.direct_participant_b
           )
           or
           (
             b.blocker_id = new.direct_participant_b
             and b.blocked_id = new.direct_participant_a
           )
       )
    then
      raise exception
        using
          errcode = '42501',
          message = 'Messaging is unavailable because one of the participants has blocked the other.';
    end if;

    return new;
  end if;

  if tg_table_name = 'message_media'
     or tg_table_name = 'message_reactions'
  then
    select
      m.conversation_id,
      m.sender_id
    into
      conversation_id_value,
      actor_id_value
    from public.messages m
    where m.id = new.message_id;
  else
    conversation_id_value := new.conversation_id;
    actor_id_value := new.sender_id;
  end if;

  if conversation_id_value is not null
     and actor_id_value is not null
     and private.agore_direct_conversation_blocked(
       conversation_id_value,
       actor_id_value
     )
  then
    raise exception
      using
        errcode = '42501',
        message = 'Messaging is unavailable because one of the participants has blocked the other.';
  end if;

  return new;
end;
$function$;
REVOKE ALL ON FUNCTION private.agore_reject_blocked_direct_interaction() FROM PUBLIC,anon,authenticated;
CREATE TRIGGER agore_reject_blocked_direct_message BEFORE INSERT ON public.messages FOR EACH ROW EXECUTE FUNCTION private.agore_reject_blocked_direct_interaction();
CREATE TRIGGER agore_reject_blocked_direct_media BEFORE INSERT ON public.message_media FOR EACH ROW EXECUTE FUNCTION private.agore_reject_blocked_direct_interaction();
CREATE TRIGGER agore_reject_blocked_direct_reaction BEFORE INSERT ON public.message_reactions FOR EACH ROW EXECUTE FUNCTION private.agore_reject_blocked_direct_interaction();
CREATE TRIGGER agore_reject_blocked_direct_conversation BEFORE INSERT ON public.conversations FOR EACH ROW EXECUTE FUNCTION private.agore_reject_blocked_direct_interaction();
COMMIT;
