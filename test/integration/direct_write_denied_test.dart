@Tags(['integration'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_backend.dart';

// A signed-in Customer writing straight to tables (no RPC) is denied, and the rows stay as they were.
// The cross-customer read bullet is already covered by fixture_test.dart, so it is not repeated. Needs env.test.json.
void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';
  late TestBackend be;
  late SupabaseClient a;
  late String paidId;
  late String paidItemId;
  late String deliveredItemId;
  late String productId;
  late String reviewId;

  setUpAll(() async {
    if (skip != null) return;
    be = await TestBackend.create();
    a = await be.signedInAs(TestUser.customerA);
    final ph = await be.insertRow('pharmacists', {
      'name': 'Dr Who',
      'photo_url': 'x',
    });
    final p = await be.insertRow('products', {
      'pharmacist_id': ph['id'],
      'name': 'Cough Relief',
    });
    productId = p['id'] as String;
    final v = await be.insertRow('product_variants', {
      'product_id': productId,
      'purity': 99.1,
      'size_label': '100ml',
      'price': 10,
      'stock': 10,
    });
    // Orders and items go in with the service key; cleanup() removes orders (items cascade).
    Future<(String, String)> seed(String status) async {
      final id = be.newId();
      await be.service.from('orders').insert({
        'id': id,
        'customer_id': be.idOf(TestUser.customerA),
        'status': status,
        'subtotal': 10,
        'shipping_fee': 50,
        'total': 60,
        'shipping_address': {'line1': '1 Main St'},
        'card_brand': 'visa',
        'card_last4': '4242',
      });
      final item = await be.service
          .from('order_items')
          .insert({
            'order_id': id,
            'variant_id': v['id'],
            'product_id': productId,
            'product_name': 'Cough Relief',
            'pharmacist_name': 'Dr Who',
            'variant_label': '100ml',
            'unit_price': 10,
            'qty': 1,
          })
          .select()
          .single();
      return (id, item['id'] as String);
    }

    (paidId, paidItemId) = await seed('paid');
    (_, deliveredItemId) = await seed('delivered');
    reviewId =
        (await be.service
                .from('reviews')
                .insert({
                  'order_item_id': deliveredItemId,
                  'product_id': productId,
                  'customer_id': be.idOf(TestUser.customerA),
                  'variant_label': '100ml',
                  'rating': 5,
                })
                .select()
                .single())['id']
            as String;
  });

  tearDownAll(() async {
    if (skip != null) return;
    await be.cleanup();
  });

  // The write must throw (RLS violation) or touch no rows.
  // [code] pins the error to RLS/grant denial (42501), not a constraint that would reject the row anyway.
  Future<void> denied(Future<dynamic> write, {String? code}) async {
    try {
      final res = await write;
      expect(res, isEmpty, reason: 'write returned rows');
      expect(
        code,
        isNull,
        reason: 'expected error $code, write was silently filtered',
      );
    } on PostgrestException catch (e) {
      if (code != null) expect(e.code, code);
    }
  }

  Future<Map<String, dynamic>> row(String table, String id) =>
      be.service.from(table).select().eq('id', id).single();

  group('direct table writes by a customer', () {
    test('cannot insert an order', () async {
      final id = be.newId();
      await denied(
        a.from('orders').insert({
          'id': id,
          'customer_id': be.idOf(TestUser.customerA),
          'status': 'paid',
          'subtotal': 1,
          'shipping_fee': 0,
          'total': 1,
          'shipping_address': {},
          'card_brand': 'visa',
          'card_last4': '4242',
        }).select(),
      );
      expect(await be.service.from('orders').select().eq('id', id), isEmpty);
    });

    test('cannot change an order status or total, or delete it', () async {
      final before = await row('orders', paidId);
      await denied(
        a
            .from('orders')
            .update({'status': 'delivered'})
            .eq('id', paidId)
            .select(),
      );
      await denied(
        a
            .from('orders')
            .update({'subtotal': 1, 'total': 51})
            .eq('id', paidId)
            .select(),
      );
      await denied(a.from('orders').delete().eq('id', paidId).select());
      expect(await row('orders', paidId), before);
    });

    test('cannot insert, update or delete order items', () async {
      final before = await row('order_items', paidItemId);
      final count =
          (await be.service.from('order_items').select().eq('order_id', paidId))
              .length;
      await denied(
        a.from('order_items').insert({
          'order_id': paidId,
          'variant_id': before['variant_id'],
          'product_id': productId,
          'product_name': 'x',
          'pharmacist_name': 'x',
          'variant_label': 'x',
          'unit_price': 1,
          'qty': 1,
        }).select(),
      );
      await denied(
        a
            .from('order_items')
            .update({'unit_price': 1})
            .eq('id', paidItemId)
            .select(),
      );
      await denied(
        a.from('order_items').delete().eq('id', paidItemId).select(),
      );
      expect(await row('order_items', paidItemId), before);
      expect(
        await be.service.from('order_items').select().eq('order_id', paidId),
        hasLength(count),
      );
    });

    test('cannot insert or update settings', () async {
      final before = await row('settings', '1');
      await denied(
        a.from('settings').update({'shipping_fee': 0}).eq('id', 1).select(),
      );
      await denied(
        a.from('settings').insert({'id': 1, 'shipping_fee': 0}).select(),
        code: '42501',
      );
      expect(await be.service.from('settings').select(), [before]);
    });

    test('cannot insert or update reviews', () async {
      final before = await row('reviews', reviewId);
      await denied(
        a.from('reviews').update({'rating': 1}).eq('id', reviewId).select(),
      );
      await denied(a.from('reviews').delete().eq('id', reviewId).select());
      await denied(
        a.from('reviews').insert({
          'order_item_id': paidItemId,
          'product_id': productId,
          'customer_id': be.idOf(TestUser.customerA),
          'variant_label': '100ml',
          'rating': 5,
        }).select(),
      );
      expect(
        await be.service
            .from('reviews')
            .select()
            .eq('order_item_id', paidItemId),
        isEmpty,
      );
      expect(await row('reviews', reviewId), before);
    });

    test(
      'cannot insert a review straight onto a delivered order item',
      () async {
        await be.service.from('reviews').delete().eq('id', reviewId);
        await denied(
          a.from('reviews').insert({
            'order_item_id': deliveredItemId,
            'product_id': productId,
            'customer_id': be.idOf(TestUser.customerA),
            'variant_label': '100ml',
            'rating': 5,
          }).select(),
        );
        expect(
          await be.service
              .from('reviews')
              .select()
              .eq('order_item_id', deliveredItemId),
          isEmpty,
        );
      },
    );
  }, skip: skip);
}
