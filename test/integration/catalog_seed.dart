import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/models/converters.dart';

import 'supabase_env.dart';

/// The login that owns the seeded delivered order and the two reviews.
const reviewerEmail = 'reviewer@pollos.test';

String _money(Money m) => const MoneyConverter().toJson(m);

/// Upserts the Fake seed's catalog, delivered order and reviews under the same
/// SeedIds. Idempotent; deletes nothing.
Future<void> seedCatalog(SupabaseEnv env) async {
  final db = env.service;
  final s = FakeStore.seeded(latency: Duration.zero);
  final reviewerId = await env.ensureUser(reviewerEmail);

  Future<void> up(String table, Iterable<Map<String, dynamic>> rows) =>
      db.from(table).upsert(rows.toList());

  await up('pharmacists', s.pharmacists.values.map((p) => p.toJson()));
  await up('categories', s.categories.values.map((c) => c.toJson()));

  final products = s.products.values.toList();
  // created_at rises with the product number, so "newest" is deterministic.
  final base = DateTime.utc(2026, 11, 1);
  await up('products', [
    for (final (i, p) in products.indexed)
      {
        'id': p.id,
        'pharmacist_id': p.pharmacistId,
        'category_id': p.categoryId,
        'name': p.name,
        'description': p.description,
        'archived': p.archived,
        'created_at': base.add(Duration(minutes: i + 1)).toIso8601String(),
      },
  ]);
  await up('product_variants', s.variants.values.map((v) => v.toJson()));
  await up('product_images', [
    for (final (i, p) in products.indexed)
      for (final (j, path) in p.images.indexed)
        {
          'id':
              '20000000-0000-4000-8000-${(i * 10 + j + 1).toString().padLeft(12, '0')}',
          'product_id': p.id,
          'path': path,
          'sort_order': j,
        },
  ]);

  // The paid order is what makes SeedIds.orderedProductId an ordered Product.
  final seeded = [SeedIds.deliveredOrderId, SeedIds.paidOrderId];
  final items = s.orderItems.values.where((i) => seeded.contains(i.orderId));
  await up('orders', [
    for (final order in [for (final id in seeded) s.orders[id]!])
      {
        'id': order.id,
        'customer_id': reviewerId,
        'status': order.status.name,
        'subtotal': _money(order.subtotal),
        'shipping_fee': _money(order.shippingFee),
        'total': _money(order.total),
        'shipping_address': s.orderAddresses[order.id]!.toJson(),
        'card_brand': 'visa',
        'card_last4': '4242',
        'created_at': order.createdAt.toIso8601String(),
        'status_updated_at': (order.statusUpdatedAt ?? order.createdAt)
            .toIso8601String(),
      },
  ]);
  await up('order_items', items.map((i) => i.toJson()));
  await up('reviews', [
    for (final r in s.reviews)
      {
        'id': r.review.id,
        'order_item_id': r.orderItemId,
        'product_id': r.review.productId,
        'customer_id': reviewerId,
        'rating': r.review.rating,
        'comment': r.review.comment,
        'variant_label': r.review.variantLabel,
        'created_at': r.review.createdAt.toIso8601String(),
      },
  ]);
}
