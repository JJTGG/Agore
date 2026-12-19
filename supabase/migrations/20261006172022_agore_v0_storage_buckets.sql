
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values
  ('avatars', 'avatars', false, 5242880, array['image/jpeg','image/png','image/webp']),
  ('post-media', 'post-media', false, 15728640, array['image/jpeg','image/png','image/webp','image/gif']),
  ('message-media', 'message-media', false, 15728640, array['image/jpeg','image/png','image/webp','image/gif','application/pdf'])
on conflict (id) do nothing;
