
create policy "agore_typing_receive_member"
on realtime.messages
for select
to authenticated
using (
  realtime.messages.extension = 'broadcast'
  and (select realtime.topic()) ~ '^conversation:[0-9a-fA-F-]{36}:typing$'
  and exists (
    select 1
    from public.conversation_members cm
    where cm.conversation_id = split_part((select realtime.topic()), ':', 2)::uuid
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);

create policy "agore_typing_send_member"
on realtime.messages
for insert
to authenticated
with check (
  realtime.messages.extension = 'broadcast'
  and (select realtime.topic()) ~ '^conversation:[0-9a-fA-F-]{36}:typing$'
  and exists (
    select 1
    from public.conversation_members cm
    where cm.conversation_id = split_part((select realtime.topic()), ':', 2)::uuid
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);
