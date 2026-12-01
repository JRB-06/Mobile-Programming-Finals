-- place_order: the only way an Order is created (architecture.md, RPC table).
-- items = [{"variant_id": uuid, "qty": int}]. Prices come from product_variants, never from the client.
-- Duplicate variant_ids are merged (qty summed). Errors (message prefix is the contract with Dart):
--   BANNED, EMPTY_CART, CARD_DECLINED, UNAVAILABLE:<variant_id>, OUT_OF_STOCK:<variant_id>.

create function public.place_order(order_id uuid, items jsonb, address_id uuid, card_id uuid)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  uid uuid := auth.uid();
  existing_customer uuid;
  addr public.addresses;
  card public.cards;
  fee numeric(10,2);
  subtotal numeric(10,2) := 0;
  line record;
  v record;
begin
  if uid is null then
    raise exception 'NOT_AUTHENTICATED' using errcode = '42501';
  end if;
  if exists (select 1 from public.profiles where id = uid and is_banned) then
    raise exception 'BANNED';
  end if;

  -- Serialises concurrent retries of the same order_id, so the check below sees a committed row.
  perform pg_advisory_xact_lock(hashtextextended(order_id::text, 0));
  select customer_id into existing_customer from public.orders where id = order_id;
  if found then
    if existing_customer <> uid then
      raise exception 'ORDER_NOT_YOURS' using errcode = '42501';
    end if;
    return order_id;
  end if;

  if items is null or jsonb_typeof(items) <> 'array' or jsonb_array_length(items) = 0 then
    raise exception 'EMPTY_CART';
  end if;
  if exists (
    select 1 from jsonb_array_elements(items) e
    where jsonb_typeof(e -> 'variant_id') <> 'string'
       or jsonb_typeof(e -> 'qty') <> 'number'
       or (e ->> 'qty')::numeric <> trunc((e ->> 'qty')::numeric)
       or (e ->> 'qty')::numeric <= 0
  ) then
    raise exception 'INVALID_ITEMS' using errcode = '22023';
  end if;

  select * into addr from public.addresses a where a.id = address_id and a.user_id = uid;
  if not found then
    raise exception 'ADDRESS_NOT_YOURS' using errcode = '42501';
  end if;
  select * into card from public.cards c where c.id = card_id and c.user_id = uid;
  if not found then
    raise exception 'CARD_NOT_YOURS' using errcode = '42501';
  end if;
  if card.last4 = '0002' then
    raise exception 'CARD_DECLINED';
  end if;

  select shipping_fee into fee from public.settings where id = 1;

  create temp table if not exists pg_temp.po_lines (variant_id uuid, qty int) on commit drop;
  truncate pg_temp.po_lines;
  insert into pg_temp.po_lines
    select (e ->> 'variant_id')::uuid, sum((e ->> 'qty')::numeric)::int
    from jsonb_array_elements(items) e group by 1;

  -- Lock in id order so two carts sharing variants cannot deadlock.
  for line in select l.variant_id, l.qty from pg_temp.po_lines l order by l.variant_id loop
    select pv.stock, pv.price, pv.archived or p.archived or ph.archived as gone into v
    from public.product_variants pv
    join public.products p on p.id = pv.product_id
    join public.pharmacists ph on ph.id = p.pharmacist_id
    where pv.id = line.variant_id
    for update of pv;
    if not found or v.gone then
      raise exception 'UNAVAILABLE:%', line.variant_id;
    end if;
    if v.stock < line.qty then
      raise exception 'OUT_OF_STOCK:%', line.variant_id;
    end if;
    update public.product_variants set stock = stock - line.qty where id = line.variant_id;
    subtotal := subtotal + v.price * line.qty;
  end loop;

  insert into public.orders (id, customer_id, status, subtotal, shipping_fee, total,
                             shipping_address, card_brand, card_last4)
  values (order_id, uid, 'paid', subtotal, fee, subtotal + fee,
          to_jsonb(addr), card.brand, card.last4);

  insert into public.order_items (order_id, variant_id, product_id, product_name, pharmacist_name,
                                  variant_label, unit_price, qty)
  select order_id, pv.id, p.id, p.name, ph.name, pv.purity::text || '% · ' || pv.size_label,
         pv.price, l.qty
  from pg_temp.po_lines l
  join public.product_variants pv on pv.id = l.variant_id
  join public.products p on p.id = pv.product_id
  join public.pharmacists ph on ph.id = p.pharmacist_id;

  return order_id;
end;
$$;

revoke execute on function public.place_order(uuid, jsonb, uuid, uuid) from public, anon;
grant execute on function public.place_order(uuid, jsonb, uuid, uuid) to authenticated;
