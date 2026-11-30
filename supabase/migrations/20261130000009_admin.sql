-- Admin RPCs: bans, Shipping Fee, dashboard and the Customers list. Error message prefix is the contract with Dart.
--   FORBIDDEN          42501  caller is not an Admin, or the target of set_ban is an Admin
--   UNAVAILABLE:<id>   P0002  set_ban: no such profile
--   INVALID_FEE        22023  set_shipping_fee: null or negative
-- Orders keep the shipping_fee they were placed with; place_order reads settings for new ones.

create or replace function public.set_ban(p_user_id uuid, p_banned boolean)
returns void
language plpgsql security definer set search_path = '' as $$
declare
  r text;
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  select p.role into r from public.profiles p where p.id = p_user_id for update;
  if not found then
    raise exception 'UNAVAILABLE:%', p_user_id using errcode = 'P0002';
  end if;
  if r = 'admin' then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  update public.profiles set is_banned = coalesce(p_banned, false) where id = p_user_id;
end;
$$;

create or replace function public.set_shipping_fee(p_fee numeric)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  if p_fee is null or p_fee < 0 then
    raise exception 'INVALID_FEE' using errcode = '22023';
  end if;
  update public.settings set shipping_fee = p_fee where id = 1;
end;
$$;

-- low_stock_count uses the same rule as the inventory adapter: non-archived variants with stock <= 5.
create or replace function public.admin_dashboard()
returns jsonb
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  return jsonb_build_object(
    'revenue', (select coalesce(sum(o.total), 0)::text from public.orders o where o.status = 'delivered'),
    'orders_by_status', (
      select jsonb_object_agg(s, (select count(*) from public.orders o where o.status = s))
      from unnest(array['paid', 'packed', 'shipped', 'delivered', 'cancelled']) s),
    'customer_count', (select count(*) from public.profiles p where p.role = 'customer'),
    'low_stock_count', (select count(*) from public.product_variants v where not v.archived and v.stock <= 5));
end;
$$;

-- One page of Customers (20 rows plus one, so the caller can tell there is a next page).
create or replace function public.admin_customers(p_query text, p_page int)
returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  pat text := '%' || replace(replace(replace(coalesce(trim(p_query), ''), '\', '\\'), '%', '\%'), '_', '\_') || '%';
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(c.j order by c.n, c.id) from (
      select p.id, p.full_name as n, jsonb_build_object(
        'id', p.id,
        'full_name', p.full_name,
        'email', coalesce(u.email, ''),
        'phone', p.phone,
        'is_banned', p.is_banned,
        'order_count', (select count(*) from public.orders o where o.customer_id = p.id),
        'created_at', p.created_at) as j
      from public.profiles p
      left join auth.users u on u.id = p.id
      where p.role = 'customer'
        and (p.full_name ilike pat or coalesce(u.email, '') ilike pat)
      order by p.full_name, p.id
      limit 21 offset greatest(coalesce(p_page, 0), 0) * 20
    ) c(id, n, j)
  ), '[]'::jsonb);
end;
$$;

revoke execute on function public.set_ban(uuid, boolean) from public, anon;
revoke execute on function public.set_shipping_fee(numeric) from public, anon;
revoke execute on function public.admin_dashboard() from public, anon;
revoke execute on function public.admin_customers(text, int) from public, anon;
grant execute on function public.set_ban(uuid, boolean) to authenticated;
grant execute on function public.set_shipping_fee(numeric) to authenticated;
grant execute on function public.admin_dashboard() to authenticated;
grant execute on function public.admin_customers(text, int) to authenticated;
