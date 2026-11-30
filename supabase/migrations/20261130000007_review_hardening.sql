-- Review hardening: the RPC is the only write path, and a comment is capped at 1000 characters.
-- review_order_item error codes (message prefix is the contract with Dart, see place_order):
--   NOT_AUTHENTICATED  42501  no signed-in user
--   ORDER_NOT_FOUND    42501  item missing, not the caller's own Order, or caller is an Admin
--   BANNED             P0001  banned customer
--   INVALID_RATING     22023  rating null or outside 1..5
--   INVALID_COMMENT    22023  comment longer than 1000 characters after trimming
--   INVALID_TRANSITION P0001  the Order is not delivered
--   ALREADY_REVIEWED   P0001  the item already has a review

revoke insert, update, delete on public.reviews from authenticated;
alter table public.reviews alter column variant_label set not null;

create or replace function public.review_order_item(
  order_item_id uuid, rating int, comment text default null)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  item record;
  new_id uuid;
  clean text := btrim(review_order_item.comment);
begin
  if uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;

  select oi.*, o.status as ord_status into item
  from public.order_items oi
  join public.orders o on o.id = oi.order_id and o.customer_id = uid
  where oi.id = review_order_item.order_item_id for update of oi;
  if not found or public.is_admin() then
    raise exception 'ORDER_NOT_FOUND' using errcode = '42501';
  end if;

  if exists (select 1 from public.profiles p where p.id = uid and p.is_banned) then
    raise exception 'BANNED';
  end if;
  if review_order_item.rating is null or review_order_item.rating not between 1 and 5 then
    raise exception 'INVALID_RATING' using errcode = '22023';
  end if;
  if length(clean) > 1000 then
    raise exception 'INVALID_COMMENT' using errcode = '22023';
  end if;
  if item.ord_status <> 'delivered' then
    raise exception 'INVALID_TRANSITION';
  end if;

  begin
    insert into public.reviews (order_item_id, product_id, customer_id, variant_label, rating, comment)
    values (item.id, item.product_id, uid, item.variant_label,
            review_order_item.rating, nullif(clean, ''))
    returning id into new_id;
  exception when unique_violation then
    raise exception 'ALREADY_REVIEWED';
  end;
  return new_id;
end;
$$;

revoke execute on function public.review_order_item(uuid, int, text) from public, anon;
grant execute on function public.review_order_item(uuid, int, text) to authenticated;
