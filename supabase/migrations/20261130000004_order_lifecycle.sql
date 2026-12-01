-- Order lifecycle RPCs. Error message prefix is the contract with Dart (see place_order).
--   NOT_AUTHENTICATED  42501  no signed-in user
--   NOT_ADMIN          42501  caller is not an Admin
--   ORDER_NOT_FOUND    42501  missing, or (Customer) not the caller's own order
--   INVALID_TRANSITION P0001  status change not allowed from the current status

-- Customer: paid/packed. Admin: paid/packed/shipped. Restores stock once, under the order row lock.
create or replace function public.cancel_order(order_id uuid)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  admin boolean;
  o public.orders;
  line record;
begin
  if uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  admin := public.is_admin();

  select * into o from public.orders x where x.id = order_id for update;
  if not found or (not admin and o.customer_id <> uid) then
    raise exception 'ORDER_NOT_FOUND' using errcode = '42501';
  end if;
  if not (o.status in ('paid', 'packed') or (admin and o.status = 'shipped')) then
    raise exception 'INVALID_TRANSITION';
  end if;

  -- Variant lock order matches place_order (variant id), so the two cannot deadlock.
  for line in
    select oi.variant_id, sum(oi.qty)::int as qty
    from public.order_items oi where oi.order_id = o.id
    group by oi.variant_id order by oi.variant_id
  loop
    perform 1 from public.product_variants pv where pv.id = line.variant_id for update;
    update public.product_variants set stock = stock + line.qty where id = line.variant_id;
  end loop;

  update public.orders set status = 'cancelled', status_updated_at = now() where id = o.id;
  return o.id;
end;
$$;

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
  if (cur, status) not in (('paid', 'packed'), ('packed', 'shipped'), ('shipped', 'delivered')) then
    raise exception 'INVALID_TRANSITION';
  end if;

  update public.orders o set status = set_order_status.status, status_updated_at = now()
  where o.id = order_id;
  return order_id;
end;
$$;

-- Admin only. Null when there is no such profile.
create or replace function public.customer_row(customer_id uuid)
returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if not public.is_admin() then
    raise exception 'NOT_ADMIN' using errcode = '42501';
  end if;

  return (
    select jsonb_build_object(
      'id', p.id,
      'full_name', p.full_name,
      'email', u.email,
      'phone', p.phone,
      'is_banned', p.is_banned,
      'order_count', (select count(*) from public.orders o where o.customer_id = p.id),
      'created_at', p.created_at)
    from public.profiles p
    left join auth.users u on u.id = p.id
    where p.id = customer_row.customer_id
  );
end;
$$;

revoke execute on function public.cancel_order(uuid) from public, anon;
revoke execute on function public.set_order_status(uuid, text) from public, anon;
revoke execute on function public.customer_row(uuid) from public, anon;
grant execute on function public.cancel_order(uuid) to authenticated;
grant execute on function public.set_order_status(uuid, text) to authenticated;
grant execute on function public.customer_row(uuid) to authenticated;
