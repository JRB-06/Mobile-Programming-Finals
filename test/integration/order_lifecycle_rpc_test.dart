@Tags(['integration'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_backend.dart';

// cancel_order, set_order_status and customer_row called as the signed-in users. Needs env.test.json.
void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';
  late TestBackend be;
  late SupabaseClient a;
  late SupabaseClient b;
  late SupabaseClient admin;

  setUpAll(() async {
    if (skip != null) return;
    be = await TestBackend.create();
    a = await be.signedInAs(TestUser.customerA);
    b = await be.signedInAs(TestUser.customerB);
    admin = await be.signedInAs(TestUser.admin);
  });

  tearDownAll(() async {
    if (skip != null) return;
    await be.cleanup();
  });

  Future<int> stockOf(String variantId) async =>
      (await be.service
              .from('product_variants')
              .select('stock')
              .eq('id', variantId)
              .single())['stock']
          as int;

  Future<String> statusOf(String id) async =>
      (await be.service
              .from('orders')
              .select('status')
              .eq('id', id)
              .single())['status']
          as String;

  Matcher rejects(String text, [String? code]) => throwsA(
    isA<PostgrestException>()
        .having((e) => e.message, 'message', startsWith(text))
        .having((e) => e.code, 'code', code ?? anything),
  );

  // Two variants (stock 10 each) and an order by A for 2 + 3 of them. Stock is 8 and 7 after.
  Future<({String id, String v1, String v2})> order() async {
    final ph = await be.insertRow('pharmacists', {
      'name': 'Dr Who',
      'photo_url': 'x',
    });
    final p = await be.insertRow('products', {
      'pharmacist_id': ph['id'],
      'name': 'Cough Relief',
    });
    Future<String> variant() async =>
        (await be.insertRow('product_variants', {
              'product_id': p['id'],
              'purity': 99.1,
              'size_label': '100ml',
              'price': 10,
              'stock': 10,
            }))['id']
            as String;
    final v1 = await variant();
    final v2 = await variant();
    final ad = await be.insertRow('addresses', {
      'user_id': be.idOf(TestUser.customerA),
      'label': 'Home',
      'line1': '1 Main St',
      'city': 'Manila',
      'province': 'NCR',
      'postal_code': '1000',
    });
    final cd = await be.insertRow('cards', {
      'user_id': be.idOf(TestUser.customerA),
      'brand': 'visa',
      'last4': '4242',
      'exp_month': 12,
      'exp_year': 2030,
    });
    final id = be.newId();
    await a.rpc(
      'place_order',
      params: {
        'order_id': id,
        'items': [
          {'variant_id': v1, 'qty': 2},
          {'variant_id': v2, 'qty': 3},
        ],
        'address_id': ad['id'],
        'card_id': cd['id'],
      },
    );
    return (id: id, v1: v1, v2: v2);
  }

  Future<DateTime> stampOf(String id) async => DateTime.parse(
    (await be.service
            .from('orders')
            .select('status_updated_at')
            .eq('id', id)
            .single())['status_updated_at']
        as String,
  );

  Future<void> setStatus(String id, String status) async =>
      be.service.from('orders').update({'status': status}).eq('id', id);

  Future<dynamic> cancel(SupabaseClient c, String id) =>
      c.rpc('cancel_order', params: {'order_id': id});
  Future<dynamic> step(SupabaseClient c, String id, String? s) =>
      c.rpc('set_order_status', params: {'order_id': id, 'status': s});

  Future<void> expectStock(
    ({String id, String v1, String v2}) o,
    int s1,
    int s2,
  ) async {
    expect(await stockOf(o.v1), s1);
    expect(await stockOf(o.v2), s2);
  }

  group('cancel_order', () {
    test('restores stock for every item and stamps the status', () async {
      final o = await order();
      await expectStock(o, 8, 7);
      final before = await stampOf(o.id);
      expect(await cancel(a, o.id), o.id);
      expect(await statusOf(o.id), 'cancelled');
      expect((await stampOf(o.id)).isAfter(before), isTrue);
      await expectStock(o, 10, 10);
    });

    test('second cancel is INVALID_TRANSITION and restores nothing', () async {
      final o = await order();
      await cancel(a, o.id);
      await expectLater(
        cancel(a, o.id),
        rejects('INVALID_TRANSITION', 'P0001'),
      );
      await expectStock(o, 10, 10);
    });

    test('two concurrent cancels restore stock once', () async {
      final o = await order();
      final res = await Future.wait([
        for (final c in [a, admin, a, admin])
          cancel(c, o.id).then<Object>((_) => 'ok', onError: (Object e) => e),
      ]);
      expect(res.where((r) => r == 'ok'), hasLength(1));
      for (final r in res.where((r) => r != 'ok')) {
        expect(
          r,
          isA<PostgrestException>().having(
            (e) => e.message,
            'm',
            startsWith('INVALID_TRANSITION'),
          ),
        );
      }
      await expectStock(o, 10, 10);
    });

    test('Customer cannot cancel shipped; Admin can', () async {
      final o = await order();
      await setStatus(o.id, 'shipped');
      await expectLater(
        cancel(a, o.id),
        rejects('INVALID_TRANSITION', 'P0001'),
      );
      expect(await statusOf(o.id), 'shipped');
      await expectStock(o, 8, 7);
      await cancel(admin, o.id);
      expect(await statusOf(o.id), 'cancelled');
      await expectStock(o, 10, 10);
    });

    test('Customer cancels packed', () async {
      final o = await order();
      await setStatus(o.id, 'packed');
      await cancel(a, o.id);
      await expectStock(o, 10, 10);
    });

    test('nobody cancels delivered or cancelled', () async {
      final o = await order();
      await setStatus(o.id, 'delivered');
      for (final c in [a, admin]) {
        await expectLater(
          cancel(c, o.id),
          rejects('INVALID_TRANSITION', 'P0001'),
        );
      }
      await setStatus(o.id, 'cancelled');
      for (final c in [a, admin]) {
        await expectLater(
          cancel(c, o.id),
          rejects('INVALID_TRANSITION', 'P0001'),
        );
      }
      await expectStock(o, 8, 7);
    });

    test("another Customer's order is ORDER_NOT_FOUND and unchanged", () async {
      final o = await order();
      await expectLater(cancel(b, o.id), rejects('ORDER_NOT_FOUND', '42501'));
      await expectLater(
        cancel(a, be.newId()),
        rejects('ORDER_NOT_FOUND', '42501'),
      );
      expect(await statusOf(o.id), 'paid');
      await expectStock(o, 8, 7);
    });

    test('banned Customer can cancel their own order', () async {
      final o = await order();
      final uid = be.idOf(TestUser.customerA);
      await be.service
          .from('profiles')
          .update({'is_banned': true})
          .eq('id', uid);
      try {
        await cancel(a, o.id);
      } finally {
        await be.service
            .from('profiles')
            .update({'is_banned': false})
            .eq('id', uid);
      }
      expect(await statusOf(o.id), 'cancelled');
      await expectStock(o, 10, 10);
    });
  });

  test(
    'cancel racing place_order on the same variants does not deadlock',
    () async {
      final o = await order(); // stock 8/7 after
      Future<dynamic> addrOf(TestUser u) async =>
          (await be.insertRow('addresses', {
            'user_id': be.idOf(u),
            'label': 'Home',
            'line1': '1 Main St',
            'city': 'Manila',
            'province': 'NCR',
            'postal_code': '1000',
          }))['id'];
      Future<dynamic> cardOf(TestUser u) async => (await be.insertRow('cards', {
        'user_id': be.idOf(u),
        'brand': 'visa',
        'last4': '4242',
        'exp_month': 12,
        'exp_year': 2030,
      }))['id'];
      final aAddr = await addrOf(TestUser.customerA),
          aCard = await cardOf(TestUser.customerA);
      final bAddr = await addrOf(TestUser.customerB),
          bCard = await cardOf(TestUser.customerB);
      Future<Object> place(
        SupabaseClient c,
        String id,
        bool reversed,
        dynamic ad,
        dynamic cd,
      ) {
        final lines = [
          {'variant_id': o.v1, 'qty': 1},
          {'variant_id': o.v2, 'qty': 1},
        ];
        return c
            .rpc(
              'place_order',
              params: {
                'order_id': id,
                'items': reversed ? lines.reversed.toList() : lines,
                'address_id': ad,
                'card_id': cd,
              },
            )
            .then<Object>((_) => 'ok', onError: (Object e) => e);
      }

      // Three more orders by A on the same variants, so there are four to cancel against four new places.
      final mine = [o.id];
      for (var i = 0; i < 3; i++) {
        final id = be.newId();
        expect(await place(a, id, false, aAddr, aCard), 'ok');
        mine.add(id);
      }
      // Stock is 5/4 now. All four cancels give back 5/6; four new places take 4/4: 10/10 - 4 = 6/6.
      final res = await Future.wait([
        for (var i = 0; i < 4; i++) ...[
          cancel(
            a,
            mine[i],
          ).then<Object>((_) => 'ok', onError: (Object e) => e),
          place(
            i.isEven ? a : b,
            be.newId(),
            i.isOdd,
            i.isEven ? aAddr : bAddr,
            i.isEven ? aCard : bCard,
          ),
        ],
      ]);
      expect(res, everyElement('ok')); // a 40P01 deadlock would show up here
      expect(await stockOf(o.v1), 6);
      expect(await stockOf(o.v2), 6);
    },
  );

  group('set_order_status', () {
    test('steps paid -> packed -> shipped -> delivered, then fails', () async {
      final o = await order();
      for (final s in ['packed', 'shipped', 'delivered']) {
        expect(await step(admin, o.id, s), o.id);
        expect(await statusOf(o.id), s);
      }
      await expectLater(
        step(admin, o.id, 'delivered'),
        rejects('INVALID_TRANSITION', 'P0001'),
      );
    });

    test('skipping, cancelled and garbage are INVALID_TRANSITION', () async {
      final o = await order();
      for (final s in <String?>[
        null,
        'shipped',
        'delivered',
        'paid',
        'cancelled',
        'garbage',
        '',
      ]) {
        await expectLater(
          step(admin, o.id, s),
          rejects('INVALID_TRANSITION', 'P0001'),
          reason: s,
        );
      }
      expect(await statusOf(o.id), 'paid');
      await expectStock(o, 8, 7);
    });

    test('Customer gets NOT_ADMIN; missing order is ORDER_NOT_FOUND', () async {
      final o = await order();
      await expectLater(step(a, o.id, 'packed'), rejects('NOT_ADMIN', '42501'));
      await expectLater(
        step(admin, be.newId(), 'packed'),
        rejects('ORDER_NOT_FOUND', '42501'),
      );
      expect(await statusOf(o.id), 'paid');
    });
  });

  group('customer_row', () {
    test('Admin gets email and order_count; unknown id is null', () async {
      await order();
      final row = await admin.rpc(
        'customer_row',
        params: {'customer_id': be.idOf(TestUser.customerA)},
      ) as Map<String, dynamic>;
      expect(row['id'], be.idOf(TestUser.customerA));
      expect(row['email'], contains(RegExp('customera', caseSensitive: false)));
      expect(row['order_count'], greaterThanOrEqualTo(1));
      expect(row['is_banned'], false);
      expect(row.keys, containsAll(['full_name', 'phone', 'created_at']));
      expect(
        await admin.rpc('customer_row', params: {'customer_id': be.newId()}),
        isNull,
      );
    });

    test('Customer gets NOT_ADMIN', () async {
      await expectLater(
        a.rpc(
          'customer_row',
          params: {'customer_id': be.idOf(TestUser.customerA)},
        ),
        rejects('NOT_ADMIN', '42501'),
      );
    });
  });

  test('anon cannot execute any of them', () async {
    final denied = throwsA(
      isA<PostgrestException>().having(
        (e) => e.message,
        'message',
        contains('permission denied for function'),
      ),
    );
    final id = be.newId();
    await expectLater(cancel(be.anon, id), denied);
    await expectLater(step(be.anon, id, 'packed'), denied);
    await expectLater(
      be.anon.rpc('customer_row', params: {'customer_id': id}),
      denied,
    );
  });
}
