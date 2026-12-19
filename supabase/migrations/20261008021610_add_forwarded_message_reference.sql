alter table public.messages
add column if not exists forwarded_from_message_id uuid
references public.messages(id)
on delete set null;