-- Replaces 20261130000004: a null status is INVALID_TRANSITION, not a 23502.
-- Admin only. Exactly the next step: paid -> packed -> shipped -> delivered.
create or replace function public.set_order_status(order_id uuid, status text)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  cur text;
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if not public.is_admin() then
    raise exception 'NOT_ADMIN' using errcode = '42501';
  end if;

  select o.status into cur from public.orders o where o.id = order_id for update;
  if not found then
    raise exception 'ORDER_NOT_FOUND' using errcode = '42501';
  end if;
  if status is null or (cur, status) not in (('paid', 'packed'), ('packed', 'shipped'), ('shipped', 'delivered')) then
    raise exception 'INVALID_TRANSITION';
  end if;

  update public.orders o set status = set_order_status.status, status_updated_at = now()
  where o.id = order_id;
  return order_id;
end;
$$;

revoke execute on function public.set_order_status(uuid, text) from public, anon;
grant execute on function public.set_order_status(uuid, text) to authenticated;
