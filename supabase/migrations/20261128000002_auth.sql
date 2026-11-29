-- Signup, profile guard and RLS for customer-owned tables.

-- Always a customer. Metadata cannot pick a role.
create function public.handle_new_user() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  insert into public.profiles (id, full_name, role)
  values (new.id, coalesce(new.raw_user_meta_data ->> 'full_name', ''), 'customer');
  return new;
end
$$;

revoke execute on function public.handle_new_user() from public, anon;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- A signed-in user can't change their own role or ban flag.
-- auth.uid() is null for the service role (seed tool, tests), which is allowed to change them.
create function public.protect_profile_columns() returns trigger
language plpgsql set search_path = '' as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    if new.id <> old.id or new.role <> old.role or new.is_banned <> old.is_banned
       or new.created_at <> old.created_at then
      raise exception 'profile id, role, ban flag and created_at can only be changed by an admin'
        using errcode = '42501';
    end if;
  end if;
  return new;
end
$$;

revoke execute on function public.protect_profile_columns() from public, anon;

create trigger profiles_protect_columns
  before update on public.profiles
  for each row execute function public.protect_profile_columns();

create policy profiles_select on public.profiles for select to authenticated
  using (id = auth.uid() or public.is_admin());
create policy profiles_update_own on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

create policy addresses_own on public.addresses for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy addresses_admin_read on public.addresses for select to authenticated
  using (public.is_admin());

create policy cards_own on public.cards for all to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy cards_admin_read on public.cards for select to authenticated
  using (public.is_admin());

-- Orders are written only by SQL functions (place_order, set_order_status, cancel_order).
create policy orders_read on public.orders for select to authenticated
  using (customer_id = auth.uid() or public.is_admin());

create policy order_items_read on public.order_items for select to authenticated
  using (
    exists (
      select 1 from public.orders o
      where o.id = order_items.order_id
        and (o.customer_id = auth.uid() or public.is_admin())
    )
  );

-- Reviews: a Customer may review only their own Order Item after delivery.
create policy reviews_read on public.reviews for select to authenticated
  using (public.product_visible(product_id));

create policy reviews_insert_own on public.reviews for insert to authenticated
  with check (
    customer_id = auth.uid()
    and exists (
      select 1 from public.order_items oi
      join public.orders o on o.id = oi.order_id
      where oi.id = reviews.order_item_id
        and oi.product_id = reviews.product_id
        and o.customer_id = auth.uid()
        and o.status = 'delivered'
    )
    and not exists (
      select 1 from public.profiles p where p.id = auth.uid() and p.is_banned
    )
  );
