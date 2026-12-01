@Tags(['integration'])
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_backend.dart';

TestBackend? _be;
TestBackend get backend => _be!;

// Runs against the hosted test project. Needs env.test.json (git-ignored).
void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  setUpAll(() async {
    if (skip != null) return;
    _be = await TestBackend.create();
  });

  tearDownAll(() async {
    await _be?.cleanup();
  });

  Future<Map<String, String>> seedProduct({
    bool productArchived = false,
    bool pharmacistArchived = false,
  }) async {
    final ph = await backend.insertRow('pharmacists',
        {'name': 'P', 'photo_url': 'x', 'archived': pharmacistArchived});
    final cat = await backend.insertRow('categories', {'name': 'c-${backend.newId()}'});
    final prod = await backend.insertRow('products', {
      'pharmacist_id': ph['id'],
      'category_id': cat['id'],
      'name': 'Prod',
      'archived': productArchived,
    });
    final variant = await backend.insertRow('product_variants',
        {'product_id': prod['id'], 'purity': 90, 'size_label': '1g', 'price': 10, 'stock': 5});
    await backend.insertRow(
        'product_images', {'product_id': prod['id'], 'path': 'a.png', 'sort_order': 0});
    return {
      'pharmacist': ph['id'] as String,
      'category': cat['id'] as String,
      'product': prod['id'] as String,
      'variant': variant['id'] as String,
    };
  }

  Future<String> seedDeliveredOrderItem(String customerId, Map<String, String> s) async {
    final order = await backend.insertRow('orders', {
      'id': backend.newId(),
      'customer_id': customerId,
      'status': 'delivered',
      'subtotal': 10,
      'shipping_fee': 50,
      'total': 60,
      'shipping_address': <String, dynamic>{},
      'card_brand': 'visa',
      'card_last4': '4242',
    });
    final item = await backend.insertRow('order_items', {
      'order_id': order['id'],
      'variant_id': s['variant'],
      'product_id': s['product'],
      'product_name': 'Prod',
      'pharmacist_name': 'P',
      'variant_label': '1g',
      'unit_price': 10,
      'qty': 1,
    });
    return item['id'] as String;
  }

  group('schema and RLS baseline', () {
    test('the signup trigger makes every new user a customer, whatever the metadata says',
        () async {
      final id = await backend.createExtraUser({'role': 'admin', 'full_name': 'x'});
      final row = await backend.service.from('profiles').select('role').eq('id', id).single();
      expect(row['role'], 'customer');
    });

    test('a customer cannot promote themselves or lift a ban', () async {
      final a = backend.idOf(TestUser.customerA);
      final before = await backend.snapshotRow('profiles', a);
      final beforeB = await backend.snapshotRow('profiles', backend.idOf(TestUser.customerB));
      try {
        await backend.service.from('profiles').update({'is_banned': true}).eq('id', a);
        final client = await backend.signedInAs(TestUser.customerA);
        await expectLater(
          client.from('profiles').update({'is_banned': false}).eq('id', a),
          throwsA(isA<PostgrestException>()),
        );
        final b = await backend.signedInAs(TestUser.customerB);
        await expectLater(
          b
              .from('profiles')
              .update({'role': 'admin'}).eq('id', backend.idOf(TestUser.customerB)),
          throwsA(isA<PostgrestException>()),
        );
      } finally {
        await backend.restoreRow('profiles', before);
        await backend.restoreRow('profiles', beforeB);
      }
    });

    test('a customer can update their own full name', () async {
      final client = await backend.signedInAs(TestUser.customerA);
      final id = backend.idOf(TestUser.customerA);
      final before = await backend.snapshotRow('profiles', id);
      try {
        await client.from('profiles').update({'full_name': 'Renamed'}).eq('id', id);
        final after = await backend.snapshotRow('profiles', id);
        expect(after['full_name'], 'Renamed');
      } finally {
        await backend.restoreRow('profiles', before);
      }
    });

    test('the anon role reads nothing from any table or view', () async {
      await seedProduct();
      const tables = [
        'profiles', 'pharmacists', 'categories', 'products', 'product_variants',
        'product_images', 'addresses', 'cards', 'settings', 'orders', 'order_items',
        'reviews', 'product_cards',
      ];
      final anon = backend.anon;
      for (final t in tables) {
        try {
          final rows = await anon.from(t).select();
          expect(rows, isEmpty, reason: t);
        } on PostgrestException catch (e) {
          expect(e.code, '42501', reason: t);
        }
      }
    });

    test('the Shipping Fee settings row is readable and defaults to 50.00', () async {
      final client = await backend.signedInAs(TestUser.customerB);
      final row = await client.from('settings').select('shipping_fee').eq('id', 1).single();
      expect(num.parse(row['shipping_fee'].toString()), 50);
    });

    test('a customer cannot read another customer address or card', () async {
      final a = backend.idOf(TestUser.customerA);
      await backend.insertRow('addresses', {
        'user_id': a, 'label': 'Home', 'line1': 'l', 'city': 'c', 'province': 'p',
        'postal_code': '1000',
      });
      await backend.insertRow('cards',
          {'user_id': a, 'brand': 'visa', 'last4': '4242', 'exp_month': 1, 'exp_year': 2030});
      final item = await seedDeliveredOrderItem(a, await seedProduct());
      final clientA = await backend.signedInAs(TestUser.customerA);
      expect(await clientA.from('addresses').select().eq('user_id', a), hasLength(1));
      expect(await clientA.from('cards').select().eq('user_id', a), hasLength(1));
      final b = await backend.signedInAs(TestUser.customerB);
      expect(await b.from('addresses').select().eq('user_id', a), isEmpty);
      expect(await b.from('cards').select().eq('user_id', a), isEmpty);
      expect(await b.from('orders').select().eq('customer_id', a), isEmpty);
      expect(await b.from('order_items').select().eq('id', item), isEmpty);
      expect(await b.from('profiles').select().eq('id', a), isEmpty);
    });
  }, skip: skip);

  group('catalog', () {
    test('tier_of thresholds', () async {
      final client = await backend.signedInAs(TestUser.customerA);
      Future<dynamic> tier(num p) => client.rpc('tier_of', params: {'purity': p});
      expect(await tier(79.9), 'street');
      expect(await tier(80), 'pharma');
      expect(await tier(98.9), 'pharma');
      expect(await tier(99), 'blue_sky');
    });

    test('product_cards lists only visible products, with their tiers', () async {
      final active = await seedProduct();
      final archived = await seedProduct(productArchived: true);
      final archivedPharmacist = await seedProduct(pharmacistArchived: true);
      final client = await backend.signedInAs(TestUser.customerA);
      final rows = await client.from('product_cards').select().inFilter('id', [
        active['product']!,
        archived['product']!,
        archivedPharmacist['product']!,
      ]);
      expect(rows.map((r) => r['id']), [active['product']]);
      expect(rows.single['tiers'], contains('pharma'));
    });

    test('check constraints reject bad variants and duplicate reviews', () async {
      final s = await seedProduct();
      Future<void> variant(Map<String, dynamic> over) => backend.service
          .from('product_variants')
          .insert({'product_id': s['product'], 'purity': 90, 'size_label': '1g', 'price': 10, 'stock': 1, ...over});
      Matcher code(String c) =>
          throwsA(isA<PostgrestException>().having((e) => e.code, 'code', c));
      await expectLater(variant({'purity': 101}), code('23514'));
      await expectLater(variant({'price': 0}), code('23514'));
      await expectLater(variant({'stock': -1}), code('23514'));

      final a = backend.idOf(TestUser.customerA);
      final item = await seedDeliveredOrderItem(a, s);
      Map<String, dynamic> review() => {
            'order_item_id': item, 'product_id': s['product'], 'customer_id': a, 'rating': 5,
            'variant_label': 'x',
          };
      await backend.insertRow('reviews', review());
      await expectLater(backend.service.from('reviews').insert(review()), code('23505'));
    });
  }, skip: skip);

  group('storage', () {
    final bytes = Uint8List.fromList([1, 2, 3]);

    test('only an admin can write product-images', () async {
      final customer = await backend.signedInAs(TestUser.customerA);
      final denied = 't-${backend.newId()}.png';
      backend.trackObject('product-images', denied);
      await expectLater(
        customer.storage.from('product-images').uploadBinary(denied, bytes),
        throwsA(isA<StorageException>()),
      );
      final admin = await backend.signedInAs(TestUser.admin);
      final path = 't-${backend.newId()}.png';
      await backend.upload(admin, 'product-images', path);
      expect(await backend.anon.storage.from('product-images').download(path), isNotEmpty);
    });

    test('avatars are private to their folder owner', () async {
      final a = backend.idOf(TestUser.customerA);
      final b = backend.idOf(TestUser.customerB);
      final clientA = await backend.signedInAs(TestUser.customerA);
      expect((await backend.service.storage.getBucket('avatars')).public, isFalse);
      await backend.upload(clientA, 'avatars', '$a/x.png');
      expect(await clientA.storage.from('avatars').download('$a/x.png'), isNotEmpty);
      backend.trackObject('avatars', '$b/x.png');
      await expectLater(
        clientA.storage.from('avatars').uploadBinary('$b/x.png', bytes),
        throwsA(isA<StorageException>()),
      );
      final clientB = await backend.signedInAs(TestUser.customerB);
      await expectLater(
        clientB.storage.from('avatars').download('$a/x.png'),
        throwsA(isA<StorageException>()),
      );
    });
  }, skip: skip);
}
