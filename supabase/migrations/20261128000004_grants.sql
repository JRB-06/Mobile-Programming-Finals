-- New Supabase projects no longer grant public tables to the API roles, so grant them here.
-- authenticated gets table rights and RLS decides which rows. service_role bypasses RLS for setup and tests.
-- anon stays without grants (see migration 1).

grant usage on schema public to authenticated, service_role;

grant select, insert, update, delete on all tables in schema public to authenticated;
grant all on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to authenticated, service_role;
grant execute on all functions in schema public to service_role;

-- Later migrations get the same table rights. Functions stay explicit: each RPC grants execute itself.
alter default privileges in schema public grant select, insert, update, delete on tables to authenticated;
alter default privileges in schema public grant all on tables to service_role;
alter default privileges in schema public grant usage, select on sequences to authenticated, service_role;
alter default privileges in schema public grant execute on functions to service_role;
