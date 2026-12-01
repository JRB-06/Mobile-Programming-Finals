-- set_shipping_fee: bound the fee so it fits numeric(10,2) and place_order's subtotal + fee cannot overflow.
--   INVALID_FEE  22023  null, NaN, negative, or above 100000.00

create or replace function public.set_shipping_fee(p_fee numeric)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_admin() then
    raise exception 'FORBIDDEN' using errcode = '42501';
  end if;
  if p_fee is null or p_fee = 'NaN'::numeric or p_fee < 0 or p_fee > 100000 then
    raise exception 'INVALID_FEE' using errcode = '22023';
  end if;
  update public.settings set shipping_fee = p_fee where id = 1;
end;
$$;
