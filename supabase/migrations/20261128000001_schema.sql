-- Los Pollos Hermanos: core schema (docs/technical/architecture.md §5).
-- Money is numeric(10,2) and Stock is an int; Tier is derived, never stored.

create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  full_name text not null default '',
  phone text,
  avatar_url text,
  role text not null default 'customer' check (role in ('customer', 'admin')),
  is_banned boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.pharmacists (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  photo_url text not null,
  specialty text,
  archived boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.categories (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  icon text
);

create table public.products (
  id uuid primary key default gen_random_uuid(),
  pharmacist_id uuid not null references public.pharmacists (id),
  category_id uuid references public.categories (id),
  name text not null,
  description text not null default '',
  archived boolean not null default false,
  created_at timestamptz not null default now()
);

create table public.product_variants (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products (id) on delete cascade,
  purity numeric(4,1) not null check (purity >= 0 and purity <= 100),
  size_label text not null,
  price numeric(10,2) not null check (price > 0),
  stock integer not null check (stock >= 0),
  archived boolean not null default false
);

create table public.product_images (
  id uuid primary key default gen_random_uuid(),
  product_id uuid not null references public.products (id) on delete cascade,
  path text not null,
  sort_order integer not null default 0
);

create table public.addresses (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  label text not null,
  line1 text not null,
  line2 text,
  city text not null,
  province text not null,
  postal_code text not null,
  country text not null default 'Philippines',
  is_default boolean not null default false
);

-- Brand, last4 and expiry only. Never the full number or CVV.
create table public.cards (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles (id) on delete cascade,
  brand text not null check (brand in ('visa', 'mastercard', 'amex')),
  last4 text not null check (last4 ~ '^[0-9]{4}$'),
  exp_month integer not null check (exp_month between 1 and 12),
  exp_year integer not null,
  is_default boolean not null default false
);

-- Single-row settings. The check pins the row to id = 1.
create table public.settings (
  id integer primary key default 1 check (id = 1),
  shipping_fee numeric(10,2) not null default 50.00 check (shipping_fee >= 0)
);
insert into public.settings (id, shipping_fee) values (1, 50.00);

-- Order id comes from the app, so place_order can be retried safely.
create table public.orders (
  id uuid primary key,
  customer_id uuid not null references public.profiles (id),
  status text not null check (status in ('paid', 'packed', 'shipped', 'delivered', 'cancelled')),
  subtotal numeric(10,2) not null check (subtotal > 0),
  shipping_fee numeric(10,2) not null check (shipping_fee >= 0),
  total numeric(10,2) not null check (total = subtotal + shipping_fee),
  shipping_address jsonb not null,
  card_brand text not null check (card_brand in ('visa', 'mastercard', 'amex')),
  card_last4 text not null check (card_last4 ~ '^[0-9]{4}$'),
  created_at timestamptz not null default now(),
  status_updated_at timestamptz not null default now()
);

-- Snapshots: name, pharmacist, variant label and unit price are copied at order time.
create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders (id) on delete cascade,
  variant_id uuid not null references public.product_variants (id),
  product_id uuid not null references public.products (id),
  product_name text not null,
  pharmacist_name text not null,
  variant_label text not null,
  unit_price numeric(10,2) not null check (unit_price > 0),
  qty integer not null check (qty > 0)
);

create table public.reviews (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null unique references public.order_items (id),
  product_id uuid not null references public.products (id),
  customer_id uuid not null references public.profiles (id),
  rating integer not null check (rating between 1 and 5),
  comment text,
  created_at timestamptz not null default now()
);

create index products_pharmacist_id_idx on public.products (pharmacist_id);
create index products_category_id_idx on public.products (category_id);
create index product_variants_product_id_idx on public.product_variants (product_id);
create index product_images_product_id_idx on public.product_images (product_id);
create index addresses_user_id_idx on public.addresses (user_id);
create index cards_user_id_idx on public.cards (user_id);
create index orders_customer_id_idx on public.orders (customer_id);
create index orders_status_idx on public.orders (status);
create index order_items_order_id_idx on public.order_items (order_id);
create index reviews_product_id_idx on public.reviews (product_id);

-- Same thresholds as Tier.fromPurity in lib/core/tier.dart.
create function public.tier_of(purity numeric) returns text
language sql immutable strict set search_path = '' as $$
  select case
    when purity < 80 then 'street'
    when purity < 99 then 'pharma'
    else 'blue_sky'
  end
$$;

-- security definer so policies can ask "is the caller an Admin" without recursing into profiles RLS.
create function public.is_admin() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.profiles where id = auth.uid() and role = 'admin'
  )
$$;

-- One place for "can the caller see this Product": not archived, its Pharmacist not archived, or Admin.
-- security definer so policies on child tables can check product visibility without the caller needing products/pharmacists rows.
create function public.product_visible(pid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select public.is_admin() or exists (
    select 1 from public.products p
    join public.pharmacists ph on ph.id = p.pharmacist_id
    where p.id = pid and not p.archived and not ph.archived
  )
$$;

-- Baseline: no anon access, RLS on every table. Policies come in the later migrations.
revoke all on all tables in schema public from anon;
revoke all on all functions in schema public from anon;
revoke execute on function public.tier_of(numeric) from public;
grant execute on function public.tier_of(numeric) to authenticated;
revoke execute on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;
revoke execute on function public.product_visible(uuid) from public;
grant execute on function public.product_visible(uuid) to authenticated;

-- Objects created by later migrations start closed to anon too.
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;
-- PUBLIC's execute comes from the global default, which a schema-scoped revoke cannot remove.
alter default privileges revoke execute on functions from public;
alter default privileges in schema public revoke execute on functions from anon;

alter table public.profiles enable row level security;
alter table public.pharmacists enable row level security;
alter table public.categories enable row level security;
alter table public.products enable row level security;
alter table public.product_variants enable row level security;
alter table public.product_images enable row level security;
alter table public.addresses enable row level security;
alter table public.cards enable row level security;
alter table public.settings enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.reviews enable row level security;
