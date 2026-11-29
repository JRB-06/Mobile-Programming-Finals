-- Catalog RLS, the product_cards view and Storage buckets.
-- Pharmacists are never auth users: only the Admin writes them, and Customers see them only while not archived.

create policy pharmacists_read on public.pharmacists for select to authenticated
  using (not archived or public.is_admin());
create policy pharmacists_admin_write on public.pharmacists for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy categories_read on public.categories for select to authenticated using (true);
create policy categories_admin_write on public.categories for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy settings_read on public.settings for select to authenticated using (true);

-- A Product is visible to Customers only while it and its Pharmacist are not archived.
create policy products_read on public.products for select to authenticated
  using (public.product_visible(id));
create policy products_admin_write on public.products for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy product_variants_read on public.product_variants for select to authenticated
  using (public.product_visible(product_id) and (not archived or public.is_admin()));
create policy product_variants_admin_write on public.product_variants for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

create policy product_images_read on public.product_images for select to authenticated
  using (public.product_visible(product_id));
create policy product_images_admin_write on public.product_images for all to authenticated
  using (public.is_admin()) with check (public.is_admin());

-- One card per visible Product. Archived Variants and Products are left out, and a Product
-- needs at least one active Variant to have a price. Security invoker: RLS still applies.
create view public.product_cards with (security_invoker = true) as
select
  p.id,
  p.name,
  (
    select pi.path from public.product_images pi
    where pi.product_id = p.id
    order by pi.sort_order, pi.id
    limit 1
  ) as image_url,
  c.name as category_name,
  ph.id as pharmacist_id,
  ph.name as pharmacist_name,
  ph.photo_url as pharmacist_photo_url,
  min(v.price) as min_price,
  max(v.price) as max_price,
  public.tier_of(max(v.purity)) as best_tier,
  bool_or(v.stock > 0) as in_stock,
  sum(v.stock) as total_stock,
  coalesce((select avg(r.rating) from public.reviews r where r.product_id = p.id), 0) as rating,
  (select count(*) from public.reviews r where r.product_id = p.id) as review_count,
  p.category_id,
  p.created_at,
  array_agg(distinct public.tier_of(v.purity)) as tiers
from public.products p
join public.pharmacists ph on ph.id = p.pharmacist_id
left join public.categories c on c.id = p.category_id
join public.product_variants v on v.product_id = p.id and not v.archived
where not p.archived and not ph.archived
group by p.id, p.name, p.category_id, p.created_at, c.name, ph.id, ph.name, ph.photo_url;

revoke all on public.product_cards from anon;
grant select on public.product_cards to authenticated;

-- Storage. product-images is public-read by URL; avatars are private, one folder per user.
insert into storage.buckets (id, name, public) values ('product-images', 'product-images', true)
  on conflict (id) do update set public = excluded.public;
insert into storage.buckets (id, name, public) values ('avatars', 'avatars', false)
  on conflict (id) do update set public = excluded.public;

create policy product_images_public_read on storage.objects for select to public
  using (bucket_id = 'product-images');
create policy product_images_admin_write on storage.objects for all to authenticated
  using (bucket_id = 'product-images' and public.is_admin())
  with check (bucket_id = 'product-images' and public.is_admin());

create policy avatars_read on storage.objects for select to authenticated
  using (
    bucket_id = 'avatars'
    and (split_part(name, '/', 1) = auth.uid()::text or public.is_admin())
  );
create policy avatars_own_write on storage.objects for all to authenticated
  using (bucket_id = 'avatars' and split_part(name, '/', 1) = auth.uid()::text)
  with check (bucket_id = 'avatars' and split_part(name, '/', 1) = auth.uid()::text);
