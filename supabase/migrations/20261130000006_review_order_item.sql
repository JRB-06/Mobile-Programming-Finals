-- Review an Order Item. Error message prefix is the contract with Dart (see place_order).
--   NOT_AUTHENTICATED  42501  no signed-in user
--   ORDER_NOT_FOUND    42501  item missing, not the caller's own Order, or caller is an Admin
--   BANNED             P0001  banned customer
--   INVALID_RATING     22023  rating null or outside 1..5
--   INVALID_TRANSITION P0001  the Order is not delivered
--   ALREADY_REVIEWED   P0001  the item already has a review

-- Reviews are publicly readable but order_items are not, so the Variant bought is snapshotted here.
alter table public.reviews add column variant_label text;
update public.reviews r set variant_label = oi.variant_label
from public.order_items oi where oi.id = r.order_item_id;

create or replace function public.review_order_item(
  order_item_id uuid, rating int, comment text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  item public.order_items;
  ord_status text;
  new_id uuid;
begin
  if uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  select oi.* into item from public.order_items oi
  where oi.id = review_order_item.order_item_id for update;
  if not found or public.is_admin() or not exists (
    select 1 from public.orders o where o.id = item.order_id and o.customer_id = uid
  ) then
    raise exception 'ORDER_NOT_FOUND' using errcode = '42501';
  end if;

  if exists (select 1 from public.profiles p where p.id = uid and p.is_banned) then
    raise exception 'BANNED';
  end if;
  if review_order_item.rating is null or review_order_item.rating not between 1 and 5 then
    raise exception 'INVALID_RATING' using errcode = '22023';
  end if;

  select o.status into ord_status from public.orders o where o.id = item.order_id;
  if ord_status <> 'delivered' then
    raise exception 'INVALID_TRANSITION';
  end if;
  if exists (select 1 from public.reviews r where r.order_item_id = item.id) then
    raise exception 'ALREADY_REVIEWED';
  end if;

  begin
    insert into public.reviews (order_item_id, product_id, customer_id, variant_label, rating, comment)
    values (item.id, item.product_id, uid, item.variant_label,
            review_order_item.rating, nullif(btrim(review_order_item.comment), ''))
    returning id into new_id;
  exception when unique_violation then
    raise exception 'ALREADY_REVIEWED';
  end;
  return new_id;
end;
$$;

-- The RPC is the only write path, as with orders.
drop policy reviews_insert_own on public.reviews;

revoke execute on function public.review_order_item(uuid, int, text) from public, anon;
grant execute on function public.review_order_item(uuid, int, text) to authenticated;
