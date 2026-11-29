-- watchUser re-emits when the Admin changes a role or ban. RLS still limits each user to their own profile row.
alter publication supabase_realtime add table public.profiles;
