
create schema if not exists private;

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  username text not null,
  display_name text not null,
  bio text,
  avatar_path text,
  account_status text not null default 'active'
    check (account_status in ('active', 'disabled', 'deleted')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index profiles_username_lower_key on public.profiles (lower(username));
create index profiles_status_idx on public.profiles (account_status);

create table public.follows (
  follower_id uuid not null references public.profiles(id) on delete cascade,
  following_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (follower_id, following_id),
  check (follower_id <> following_id)
);

create index follows_following_id_idx on public.follows (following_id);

create table public.blocks (
  blocker_id uuid not null references public.profiles(id) on delete cascade,
  blocked_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (blocker_id, blocked_id),
  check (blocker_id <> blocked_id)
);

create index blocks_blocked_id_idx on public.blocks (blocked_id);

create table public.posts (
  id uuid primary key default gen_random_uuid(),
  author_id uuid not null references public.profiles(id) on delete cascade,
  content text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  check (char_length(content) <= 10000)
);

create index posts_feed_idx on public.posts (created_at desc) where deleted_at is null;
create index posts_author_idx on public.posts (author_id, created_at desc);

create table public.post_media (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  storage_path text not null,
  mime_type text not null,
  size_bytes bigint not null check (size_bytes > 0),
  width integer check (width is null or width > 0),
  height integer check (height is null or height > 0),
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now()
);

create index post_media_post_idx on public.post_media (post_id, sort_order);

create table public.comments (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  author_id uuid not null references public.profiles(id) on delete cascade,
  parent_comment_id uuid references public.comments(id) on delete cascade,
  content text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  check (char_length(content) <= 5000)
);

create index comments_post_idx on public.comments (post_id, created_at);
create index comments_parent_idx on public.comments (parent_comment_id);

create table public.post_reactions (
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  reaction_type text not null,
  created_at timestamptz not null default now(),
  primary key (post_id, user_id),
  check (reaction_type in ('like', 'love', 'laugh', 'care', 'wow', 'sad', 'angry'))
);

create table public.reposts (
  id uuid primary key default gen_random_uuid(),
  post_id uuid not null references public.posts(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (post_id, user_id)
);

create index reposts_user_idx on public.reposts (user_id, created_at desc);

create table public.conversations (
  id uuid primary key default gen_random_uuid(),
  type text not null check (type in ('direct', 'group')),
  created_by uuid not null references public.profiles(id) on delete cascade,
  name text,
  description text,
  image_path text,
  direct_participant_a uuid references public.profiles(id) on delete cascade,
  direct_participant_b uuid references public.profiles(id) on delete cascade,
  last_message_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (
    (type = 'group' and direct_participant_a is null and direct_participant_b is null)
    or
    (type = 'direct'
      and direct_participant_a is not null
      and direct_participant_b is not null
      and direct_participant_a <> direct_participant_b
      and direct_participant_a < direct_participant_b
      and name is null
      and description is null
      and image_path is null
    )
  )
);

create unique index conversations_direct_pair_key
  on public.conversations (direct_participant_a, direct_participant_b)
  where type = 'direct';

create index conversations_created_by_idx on public.conversations (created_by);
create index conversations_last_message_idx on public.conversations (last_message_at desc nulls last);

create table public.conversation_members (
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'member' check (role in ('member', 'admin')),
  joined_at timestamptz not null default now(),
  left_at timestamptz,
  last_read_at timestamptz,
  primary key (conversation_id, user_id)
);

create index conversation_members_user_active_idx
  on public.conversation_members (user_id, conversation_id)
  where left_at is null;
create index conversation_members_conversation_active_idx
  on public.conversation_members (conversation_id, user_id)
  where left_at is null;

create table public.messages (
  id uuid primary key default gen_random_uuid(),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id uuid references public.profiles(id) on delete set null,
  content text,
  reply_to_message_id uuid references public.messages(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz,
  check (content is null or char_length(content) <= 10000)
);

create index messages_conversation_feed_idx on public.messages (conversation_id, created_at desc);

create table public.message_media (
  id uuid primary key default gen_random_uuid(),
  message_id uuid not null references public.messages(id) on delete cascade,
  media_type text not null check (media_type in ('image', 'file')),
  storage_path text not null,
  file_name text,
  mime_type text not null,
  size_bytes bigint not null check (size_bytes > 0),
  width integer check (width is null or width > 0),
  height integer check (height is null or height > 0),
  created_at timestamptz not null default now()
);

create index message_media_message_idx on public.message_media (message_id);

create table public.message_reactions (
  message_id uuid not null references public.messages(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  reaction_type text not null,
  created_at timestamptz not null default now(),
  primary key (message_id, user_id),
  check (reaction_type in ('like', 'love', 'laugh', 'care', 'wow', 'sad', 'angry'))
);

create table public.notifications (
  id uuid primary key default gen_random_uuid(),
  recipient_id uuid not null references public.profiles(id) on delete cascade,
  actor_id uuid references public.profiles(id) on delete set null,
  type text not null,
  entity_id uuid,
  data jsonb not null default '{}'::jsonb,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create index notifications_recipient_idx
  on public.notifications (recipient_id, created_at desc);
create index notifications_unread_idx
  on public.notifications (recipient_id, created_at desc)
  where read_at is null;

create table public.notification_preferences (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  follows boolean not null default true,
  reactions boolean not null default true,
  comments boolean not null default true,
  reposts boolean not null default true,
  messages boolean not null default true,
  group_activity boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.user_settings (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  theme text not null default 'system' check (theme in ('system', 'light', 'dark')),
  allow_messages_from text not null default 'everyone'
    check (allow_messages_from in ('everyone', 'followers')),
  show_activity_status boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.reports (
  id uuid primary key default gen_random_uuid(),
  reporter_id uuid not null references public.profiles(id) on delete cascade,
  target_type text not null check (target_type in ('profile', 'post', 'comment', 'message', 'group')),
  target_id uuid not null,
  reason text not null,
  details text,
  status text not null default 'pending'
    check (status in ('pending', 'reviewed', 'actioned', 'dismissed')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index reports_status_idx on public.reports (status, created_at);
create index reports_reporter_idx on public.reports (reporter_id, created_at desc);

create table private.admin_users (
  user_id uuid primary key references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);

create table private.moderation_actions (
  id uuid primary key default gen_random_uuid(),
  admin_user_id uuid not null references private.admin_users(user_id) on delete cascade,
  action text not null,
  target_type text not null,
  target_id uuid,
  reason text,
  created_at timestamptz not null default now()
);

create index private_moderation_actions_created_idx
  on private.moderation_actions (created_at desc);

create table private.platform_invites (
  id uuid primary key default gen_random_uuid(),
  code_hash text not null unique,
  created_by uuid references public.profiles(id) on delete set null,
  max_uses integer not null default 1 check (max_uses > 0),
  uses_count integer not null default 0 check (uses_count >= 0 and uses_count <= max_uses),
  expires_at timestamptz,
  revoked_at timestamptz,
  created_at timestamptz not null default now()
);

create index private_platform_invites_expiry_idx
  on private.platform_invites (expires_at)
  where revoked_at is null;

create or replace function public.set_updated_at()
returns trigger
language plpgsql
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger profiles_set_updated_at
before update on public.profiles
for each row execute function public.set_updated_at();

create trigger posts_set_updated_at
before update on public.posts
for each row execute function public.set_updated_at();

create trigger comments_set_updated_at
before update on public.comments
for each row execute function public.set_updated_at();

create trigger conversations_set_updated_at
before update on public.conversations
for each row execute function public.set_updated_at();

create trigger messages_set_updated_at
before update on public.messages
for each row execute function public.set_updated_at();

create trigger notification_preferences_set_updated_at
before update on public.notification_preferences
for each row execute function public.set_updated_at();

create trigger user_settings_set_updated_at
before update on public.user_settings
for each row execute function public.set_updated_at();

create trigger reports_set_updated_at
before update on public.reports
for each row execute function public.set_updated_at();

alter table public.profiles enable row level security;
alter table public.follows enable row level security;
alter table public.blocks enable row level security;
alter table public.posts enable row level security;
alter table public.post_media enable row level security;
alter table public.comments enable row level security;
alter table public.post_reactions enable row level security;
alter table public.reposts enable row level security;
alter table public.conversations enable row level security;
alter table public.conversation_members enable row level security;
alter table public.messages enable row level security;
alter table public.message_media enable row level security;
alter table public.message_reactions enable row level security;
alter table public.notifications enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.user_settings enable row level security;
alter table public.reports enable row level security;

alter table private.admin_users enable row level security;
alter table private.moderation_actions enable row level security;
alter table private.platform_invites enable row level security;

create policy "profiles_select_active"
on public.profiles for select
to authenticated
using (account_status = 'active');

create policy "profiles_insert_self"
on public.profiles for insert
to authenticated
with check ((select auth.uid()) = id);

create policy "profiles_update_self"
on public.profiles for update
to authenticated
using ((select auth.uid()) = id)
with check ((select auth.uid()) = id);

create policy "follows_select_authenticated"
on public.follows for select
to authenticated
using (true);

create policy "follows_insert_self"
on public.follows for insert
to authenticated
with check ((select auth.uid()) = follower_id);

create policy "follows_delete_self"
on public.follows for delete
to authenticated
using ((select auth.uid()) = follower_id);

create policy "blocks_select_self"
on public.blocks for select
to authenticated
using ((select auth.uid()) = blocker_id);

create policy "blocks_insert_self"
on public.blocks for insert
to authenticated
with check ((select auth.uid()) = blocker_id);

create policy "blocks_delete_self"
on public.blocks for delete
to authenticated
using ((select auth.uid()) = blocker_id);

create policy "posts_select_visible"
on public.posts for select
to authenticated
using (
  deleted_at is null
  and exists (
    select 1 from public.profiles p
    where p.id = posts.author_id
      and p.account_status = 'active'
  )
  and not exists (
    select 1 from public.blocks b
    where (b.blocker_id = (select auth.uid()) and b.blocked_id = posts.author_id)
       or (b.blocker_id = posts.author_id and b.blocked_id = (select auth.uid()))
  )
);

create policy "posts_insert_self"
on public.posts for insert
to authenticated
with check ((select auth.uid()) = author_id);

create policy "posts_update_self"
on public.posts for update
to authenticated
using ((select auth.uid()) = author_id)
with check ((select auth.uid()) = author_id);

create policy "posts_delete_self"
on public.posts for delete
to authenticated
using ((select auth.uid()) = author_id);

create policy "post_media_select_visible_post"
on public.post_media for select
to authenticated
using (
  exists (
    select 1 from public.posts p
    where p.id = post_media.post_id
      and p.deleted_at is null
      and exists (
        select 1 from public.profiles pr
        where pr.id = p.author_id
          and pr.account_status = 'active'
      )
  )
);

create policy "post_media_manage_own_post"
on public.post_media for all
to authenticated
using (
  exists (
    select 1 from public.posts p
    where p.id = post_media.post_id and p.author_id = (select auth.uid())
  )
)
with check (
  exists (
    select 1 from public.posts p
    where p.id = post_media.post_id and p.author_id = (select auth.uid())
  )
);

create policy "comments_select_visible"
on public.comments for select
to authenticated
using (
  deleted_at is null
  and exists (
    select 1 from public.posts p
    where p.id = comments.post_id
      and p.deleted_at is null
  )
);

create policy "comments_insert_self"
on public.comments for insert
to authenticated
with check ((select auth.uid()) = author_id);

create policy "comments_update_self"
on public.comments for update
to authenticated
using ((select auth.uid()) = author_id)
with check ((select auth.uid()) = author_id);

create policy "comments_delete_self"
on public.comments for delete
to authenticated
using ((select auth.uid()) = author_id);

create policy "post_reactions_select"
on public.post_reactions for select
to authenticated
using (
  exists (
    select 1 from public.posts p
    where p.id = post_reactions.post_id and p.deleted_at is null
  )
);

create policy "post_reactions_insert_self"
on public.post_reactions for insert
to authenticated
with check ((select auth.uid()) = user_id);

create policy "post_reactions_update_self"
on public.post_reactions for update
to authenticated
using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);

create policy "post_reactions_delete_self"
on public.post_reactions for delete
to authenticated
using ((select auth.uid()) = user_id);

create policy "reposts_select"
on public.reposts for select
to authenticated
using (
  exists (
    select 1 from public.posts p
    where p.id = reposts.post_id and p.deleted_at is null
  )
);

create policy "reposts_insert_self"
on public.reposts for insert
to authenticated
with check ((select auth.uid()) = user_id);

create policy "reposts_delete_self"
on public.reposts for delete
to authenticated
using ((select auth.uid()) = user_id);

create policy "conversations_select_member"
on public.conversations for select
to authenticated
using (
  exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id = conversations.id
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);

create policy "conversations_insert_self"
on public.conversations for insert
to authenticated
with check ((select auth.uid()) = created_by);

create policy "conversations_update_group_creator"
on public.conversations for update
to authenticated
using (
  type = 'group'
  and created_by = (select auth.uid())
)
with check (
  type = 'group'
  and created_by = (select auth.uid())
);

create policy "conversation_members_select_member"
on public.conversation_members for select
to authenticated
using (
  exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id = conversation_members.conversation_id
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);

create policy "conversation_members_insert_self"
on public.conversation_members for insert
to authenticated
with check ((select auth.uid()) = user_id);

create policy "conversation_members_update_self_read"
on public.conversation_members for update
to authenticated
using ((select auth.uid()) = user_id)
with check (
  (select auth.uid()) = user_id
  and role = conversation_members.role
  and joined_at = conversation_members.joined_at
);

create policy "conversation_members_delete_self"
on public.conversation_members for delete
to authenticated
using ((select auth.uid()) = user_id);

create policy "messages_select_member"
on public.messages for select
to authenticated
using (
  exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id = messages.conversation_id
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);

create policy "messages_insert_self"
on public.messages for insert
to authenticated
with check (
  sender_id = (select auth.uid())
  and exists (
    select 1 from public.conversation_members cm
    where cm.conversation_id = messages.conversation_id
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);

create policy "messages_update_self"
on public.messages for update
to authenticated
using (sender_id = (select auth.uid()))
with check (sender_id = (select auth.uid()));

create policy "messages_delete_self"
on public.messages for delete
to authenticated
using (sender_id = (select auth.uid()));

create policy "message_media_select_member"
on public.message_media for select
to authenticated
using (
  exists (
    select 1
    from public.messages m
    join public.conversation_members cm
      on cm.conversation_id = m.conversation_id
    where m.id = message_media.message_id
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);

create policy "message_media_manage_own_message"
on public.message_media for all
to authenticated
using (
  exists (
    select 1
    from public.messages m
    where m.id = message_media.message_id
      and m.sender_id = (select auth.uid())
  )
)
with check (
  exists (
    select 1
    from public.messages m
    where m.id = message_media.message_id
      and m.sender_id = (select auth.uid())
  )
);

create policy "message_reactions_select_member"
on public.message_reactions for select
to authenticated
using (
  exists (
    select 1
    from public.messages m
    join public.conversation_members cm
      on cm.conversation_id = m.conversation_id
    where m.id = message_reactions.message_id
      and cm.user_id = (select auth.uid())
      and cm.left_at is null
  )
);

create policy "message_reactions_insert_self"
on public.message_reactions for insert
to authenticated
with check ((select auth.uid()) = user_id);

create policy "message_reactions_update_self"
on public.message_reactions for update
to authenticated
using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);

create policy "message_reactions_delete_self"
on public.message_reactions for delete
to authenticated
using ((select auth.uid()) = user_id);

create policy "notifications_select_self"
on public.notifications for select
to authenticated
using ((select auth.uid()) = recipient_id);

create policy "notifications_update_self"
on public.notifications for update
to authenticated
using ((select auth.uid()) = recipient_id)
with check ((select auth.uid()) = recipient_id);

create policy "notification_preferences_select_self"
on public.notification_preferences for select
to authenticated
using ((select auth.uid()) = user_id);

create policy "notification_preferences_insert_self"
on public.notification_preferences for insert
to authenticated
with check ((select auth.uid()) = user_id);

create policy "notification_preferences_update_self"
on public.notification_preferences for update
to authenticated
using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);

create policy "user_settings_select_self"
on public.user_settings for select
to authenticated
using ((select auth.uid()) = user_id);

create policy "user_settings_insert_self"
on public.user_settings for insert
to authenticated
with check ((select auth.uid()) = user_id);

create policy "user_settings_update_self"
on public.user_settings for update
to authenticated
using ((select auth.uid()) = user_id)
with check ((select auth.uid()) = user_id);

create policy "reports_insert_self"
on public.reports for insert
to authenticated
with check ((select auth.uid()) = reporter_id);

create policy "reports_select_self"
on public.reports for select
to authenticated
using ((select auth.uid()) = reporter_id);
