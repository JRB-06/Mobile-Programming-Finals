-- Create or update a Product and its Variants in one transaction. Error message prefix is the contract with Dart.
--   FORBIDDEN          42501  caller is not an Admin
--   UNAVAILABLE:<id>   P0002  unknown product, pharmacist, category, or a variant of another product
--   INVALID_PURITY     22023  outside 0..100
--   INVALID_PRICE      22023  not above 0
--   INVALID_STOCK      22023  below 0; an existing Variant with loaded_stock missing or not a non-negative integer; a Variant id listed twice
--   STOCK_CHANGED:<id> P0001  an existing Variant's stock is neither loaded_stock nor the new stock
--   INVALID_NAME       22023  product name null or blank
--   INVALID_SIZE_LABEL 22023  variant size_label null or blank
-- Variants with an id update, without an id insert; variants not listed stay as they are.
-- An existing Variant's stock is compare-and-set: written only while it still equals loaded_stock (the value the Admin's
-- form started from). Already equal to the new stock counts as success, so retrying a committed save is harmless.

create or replace function public.save_product(p jsonb)
returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  pid uuid := nullif(p->>'id', '')::uuid;
  ph uuid := (p->>'pharmacist_id')::uuid;
  cat uuid := nullif(p->>'category_id', '')::uuid;
  v jsonb;
  vid uuid;
  val numeric;
  cur int;
  ids uuid[];
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;

  if not exists (select 1 from public.pharmacists where id = ph) then
    raise exception 'UNAVAILABLE:%', ph using errcode = 'P0002';
  end if;
  if cat is not null and not exists (select 1 from public.categories where id = cat) then
    raise exception 'UNAVAILABLE:%', cat using errcode = 'P0002';
  end if;
  if pid is not null and not exists (select 1 from public.products where id = pid) then
    raise exception 'UNAVAILABLE:%', pid using errcode = 'P0002';
  end if;

  if nullif(btrim(p->>'name'), '') is null then
    raise exception 'INVALID_NAME' using errcode = '22023';
  end if;

  for v in select * from jsonb_array_elements(coalesce(p->'variants', '[]'::jsonb)) loop
    vid := nullif(v->>'id', '')::uuid;
    if vid is not null and not exists (
      select 1 from public.product_variants where id = vid and product_id is not distinct from pid
    ) then
      raise exception 'UNAVAILABLE:%', vid using errcode = 'P0002';
    end if;
    val := (v->>'purity')::numeric;
    if val is null or val < 0 or val > 100 then
      raise exception 'INVALID_PURITY' using errcode = '22023';
    end if;
    val := (v->>'price')::numeric;
    if val is null or val <= 0 then
      raise exception 'INVALID_PRICE' using errcode = '22023';
    end if;
    val := (v->>'stock')::numeric;
    if val is null or val < 0
       or (vid is not null and coalesce(v->>'loaded_stock', '') !~ '^[0-9]{1,9}$') then
      raise exception 'INVALID_STOCK' using errcode = '22023';
    end if;
    if nullif(btrim(v->>'size_label'), '') is null then
      raise exception 'INVALID_SIZE_LABEL' using errcode = '22023';
    end if;
  end loop;

  select coalesce(array_agg((e->>'id')::uuid order by (e->>'id')::uuid), '{}') into ids
  from jsonb_array_elements(coalesce(p->'variants', '[]'::jsonb)) e
  where nullif(e->>'id', '') is not null;
  if (select count(distinct i) from unnest(ids) i) <> cardinality(ids) then
    raise exception 'INVALID_STOCK' using errcode = '22023';
  end if;
  -- Lock in id order, like place_order and cancel_order, so concurrent saves and sales cannot deadlock.
  perform 1 from public.product_variants where id = any(ids) order by id for update;

  if pid is null then
    insert into public.products (pharmacist_id, category_id, name, description)
    values (ph, cat, p->>'name', coalesce(p->>'description', ''))
    returning id into pid;
  else
    update public.products
    set pharmacist_id = ph, category_id = cat, name = p->>'name',
        description = coalesce(p->>'description', '')
    where id = pid;
  end if;

  for v in select * from jsonb_array_elements(coalesce(p->'variants', '[]'::jsonb)) loop
    vid := nullif(v->>'id', '')::uuid;
    if vid is null then
      insert into public.product_variants (product_id, purity, size_label, price, stock, archived)
      values (pid, (v->>'purity')::numeric, v->>'size_label', (v->>'price')::numeric,
              (v->>'stock')::int, coalesce((v->>'archived')::boolean, false));
    else
      select stock into cur from public.product_variants where id = vid;
      if not found then
        raise exception 'UNAVAILABLE:%', vid using errcode = 'P0002';
      end if;
      if cur not in ((v->>'loaded_stock')::int, (v->>'stock')::int) then
        raise exception 'STOCK_CHANGED:%', vid using errcode = 'P0001';
      end if;
      update public.product_variants
      set purity = (v->>'purity')::numeric, size_label = v->>'size_label',
          price = (v->>'price')::numeric, stock = (v->>'stock')::int,
          archived = coalesce((v->>'archived')::boolean, false)
      where id = vid;
    end if;
  end loop;

  return pid;
end;
$$;

revoke execute on function public.save_product(jsonb) from public, anon;
grant execute on function public.save_product(jsonb) to authenticated;
