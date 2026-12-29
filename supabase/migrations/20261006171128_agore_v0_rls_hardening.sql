
drop policy if exists "conversation_members_insert_self" on public.conversation_members;

create policy "conversation_members_insert_creator_admin"
on public.conversation_members for insert
to authenticated
with check (
  role = 'admin'
  and exists (
    select 1
    from public.conversations c
    where c.id = conversation_members.conversation_id
      and c.created_by = (select auth.uid())
      and c.type = 'group'
  )
);

alter function public.set_updated_at() set search_path = public;

create index comments_author_idx on public.comments (author_id, created_at desc);
create index conversations_direct_participant_b_idx
  on public.conversations (direct_participant_b)
  where type = 'direct';
create index message_reactions_user_idx
  on public.message_reactions (user_id, message_id);
create index messages_reply_to_idx on public.messages (reply_to_message_id);
create index messages_sender_idx on public.messages (sender_id, created_at desc);
create index notifications_actor_idx on public.notifications (actor_id, created_at desc);
create index post_reactions_user_idx on public.post_reactions (user_id, post_id);
create index private_moderation_actions_admin_idx
  on private.moderation_actions (admin_user_id, created_at desc);
create index private_platform_invites_created_by_idx
  on private.platform_invites (created_by, created_at desc);
