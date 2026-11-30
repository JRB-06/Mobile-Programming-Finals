@Tags(['integration'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_backend.dart';

// place_order called directly as the signed-in customers. Needs env.test.json.
void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';
  late TestBackend be;
  late SupabaseClient a;
  late SupabaseClient b;
  late num fee;

  setUpAll(() async {
    if (skip != null) return;
    be = await TestBackend.create();
    a = await be.signedInAs(TestUser.customerA);
    b = await be.signedInAs(TestUser.customerB);
    fee =
        (await be.service
                .from('settings')
                .select()
                .eq('id', 1)
                .single())['shipping_fee']
            as num;
  });

  tearDownAll(() async {
    if (skip != null) return;
    await be.cleanup();
  });

  Future<Map<String, dynamic>> pharmacist({bool archived = false}) =>
      be.insertRow('pharmacists', {
        'name': 'Dr Who',
        'photo_url': 'x',
        'archived': archived,
      });

  Future<Map<String, dynamic>> product(String phId, {bool archived = false}) =>
      be.insertRow('products', {
        'pharmacist_id': phId,
        'name': 'Cough Relief',
        'archived': archived,
      });

  Future<Map<String, dynamic>> variant(
    String prodId, {
    num price = 10,
    int stock = 5,
    bool archived = false,
    num purity = 99.1,
  }) => be.insertRow('product_variants', {
    'product_id': prodId,
    'purity': purity,
    'size_label': '100ml',
    'price': price,
    'stock': stock,
    'archived': archived,
  });

  Future<Map<String, dynamic>> address(TestUser u) =>
      be.insertRow('addresses', {
        'user_id': be.idOf(u),
        'label': 'Home',
        'line1': '1 Main St',
        'city': 'Manila',
        'province': 'NCR',
        'postal_code': '1000',
      });

  Future<Map<String, dynamic>> card(TestUser u, {String last4 = '4242'}) =>
      be.insertRow('cards', {
        'user_id': be.idOf(u),
        'brand': 'visa',
        'last4': last4,
        'exp_month': 12,
        'exp_year': 2030,
      });

  Future<int> stockOf(String variantId) async =>
      (await be.service
              .from('product_variants')
              .select('stock')
              .eq('id', variantId)
              .single())['stock']
          as int;

  Future<dynamic> place(
    SupabaseClient c,
    String? orderId,
    Object? items,
    String addr,
    String cardId,
  ) => c.rpc(
    'place_order',
    params: {
      'order_id': orderId,
      'items': items,
      'address_id': addr,
      'card_id': cardId,
    },
  );

  Matcher rejects(String text) => throwsA(
    isA<PostgrestException>().having(
      (e) => e.message,
      'message',
      startsWith(text),
    ),
  );

  Future<int> orderCount(String id) async =>
      (await be.service.from('orders').select('id').eq('id', id)).length;

  // Error code and message prefix, for the 42501 refusals.
  Matcher refusedWith(String text) => throwsA(
    isA<PostgrestException>()
        .having((e) => e.code, 'code', '42501')
        .having((e) => e.message, 'message', startsWith(text)),
  );

  // A fresh, valid catalog + A's address and a good card.
  Future<({String ph, String prod, String v, String addr, String card})> setup({
    int stock = 5,
  }) async {
    final ph = await pharmacist();
    final p = await product(ph['id']);
    final v = await variant(p['id'], stock: stock);
    final ad = await address(TestUser.customerA);
    final cd = await card(TestUser.customerA);
    return (
      ph: ph['id'] as String,
      prod: p['id'] as String,
      v: v['id'] as String,
      addr: ad['id'] as String,
      card: cd['id'] as String,
    );
  }

  test('success: snapshots, stock, totals; client price is ignored', () async {
    final s = await setup();
    final id = be.newId();
    final res = await place(
      a,
      id,
      [
        {'variant_id': s.v, 'qty': 2, 'price': 0.01, 'unit_price': 0.01},
      ],
      s.addr,
      s.card,
    );
    expect(res, id);
    final o = await be.service
        .from('orders')
        .select('*, order_items(*)')
        .eq('id', id)
        .single();
    expect(o['status'], 'paid');
    expect(o['customer_id'], be.idOf(TestUser.customerA));
    expect(o['subtotal'], 20);
    expect(o['shipping_fee'], fee);
    expect(o['total'], 20 + fee);
    expect(o['card_brand'], 'visa');
    expect(o['card_last4'], '4242');
    expect((o['shipping_address'] as Map)['line1'], '1 Main St');
    final item = (o['order_items'] as List).single as Map;
    expect(item['product_name'], 'Cough Relief');
    expect(item['pharmacist_name'], 'Dr Who');
    expect(item['variant_label'], '99.1% · 100ml');
    expect(item['unit_price'], 10);
    expect(item['qty'], 2);
    expect(item['product_id'], s.prod);
    expect(await stockOf(s.v), 3);
  });

  test(
    'retry with the same order_id returns it and decrements stock once',
    () async {
      final s = await setup();
      final id = be.newId();
      final items = [
        {'variant_id': s.v, 'qty': 1},
      ];
      expect(await place(a, id, items, s.addr, s.card), id);
      expect(await place(a, id, items, s.addr, s.card), id);
      expect(
        await Future.wait([
          place(a, id, items, s.addr, s.card),
          place(a, id, items, s.addr, s.card),
        ]),
        [id, id],
      );
      expect(await stockOf(s.v), 4);
    },
  );

  test('five concurrent orders for the last unit: one wins, losers get OUT_OF_STOCK', () async {
    final s = await setup(stock: 1);
    final items = [
      {'variant_id': s.v, 'qty': 1},
    ];
    final bAddr = (await address(TestUser.customerB))['id'] as String;
    final bCard = (await card(TestUser.customerB))['id'] as String;
    final results = await Future.wait(
      List.generate(5, (i) {
        final isA = i.isEven;
        return place(
          isA ? a : b,
          be.newId(),
          items,
          isA ? s.addr : bAddr,
          isA ? s.card : bCard,
        ).then<Object>((_) => 'ok', onError: (Object e) => e);
      }),
    );
    expect(results.where((r) => r == 'ok'), hasLength(1));
    for (final r in results.where((r) => r != 'ok')) {
      expect(
        r,
        isA<PostgrestException>().having(
          (e) => e.message,
          'message',
          startsWith('OUT_OF_STOCK:'),
        ),
      );
    }
    expect(await stockOf(s.v), 0);
  });

  test(
    'first-time concurrent calls with one new order_id make one order',
    () async {
      final s = await setup();
      final id = be.newId();
      final items = [
        {'variant_id': s.v, 'qty': 1},
      ];
      expect(
        await Future.wait([
          place(a, id, items, s.addr, s.card),
          place(a, id, items, s.addr, s.card),
        ]),
        [id, id],
      );
      expect(await orderCount(id), 1);
      expect(await stockOf(s.v), 4);
    },
  );

  test('opposite line orders do not deadlock', () async {
    final s = await setup();
    final y = (await variant(s.prod))['id'] as String;
    final bAddr = (await address(TestUser.customerB))['id'] as String;
    final bCard = (await card(TestUser.customerB))['id'] as String;
    final ids = [be.newId(), be.newId()];
    final res = await Future.wait([
      place(
        a,
        ids[0],
        [
          {'variant_id': s.v, 'qty': 1},
          {'variant_id': y, 'qty': 1},
        ],
        s.addr,
        s.card,
      ),
      place(
        b,
        ids[1],
        [
          {'variant_id': y, 'qty': 1},
          {'variant_id': s.v, 'qty': 1},
        ],
        bAddr,
        bCard,
      ),
    ]);
    expect(res, ids);
    expect(await stockOf(s.v), 3);
    expect(await stockOf(y), 3);
  });

  group(
    'unavailable and out of stock change nothing in a multi-line order',
    () {
      Future<void> expectRefused(
        Future<({String v, String bad})> Function() build,
        String prefix,
      ) async {
        final s = await setup();
        final t = await build();
        final good = s.v;
        final id = be.newId();
        await expectLater(
          place(
            a,
            id,
            [
              {'variant_id': good, 'qty': 1},
              {'variant_id': t.v, 'qty': 3},
            ],
            s.addr,
            s.card,
          ),
          rejects('$prefix:${t.bad}'),
        );
        expect(await stockOf(good), 5);
        expect(
          await be.service.from('orders').select('id').eq('id', id),
          isEmpty,
        );
      }

      test(
        'OUT_OF_STOCK',
        () => expectRefused(() async {
          final p = await product((await pharmacist())['id']);
          final v = await variant(p['id'], stock: 2);
          return (v: v['id'] as String, bad: v['id'] as String);
        }, 'OUT_OF_STOCK'),
      );

      test(
        'UNAVAILABLE: archived variant',
        () => expectRefused(() async {
          final p = await product((await pharmacist())['id']);
          final v = await variant(p['id'], archived: true);
          return (v: v['id'] as String, bad: v['id'] as String);
        }, 'UNAVAILABLE'),
      );

      test(
        'UNAVAILABLE: archived product',
        () => expectRefused(() async {
          final p = await product((await pharmacist())['id'], archived: true);
          final v = await variant(p['id']);
          return (v: v['id'] as String, bad: v['id'] as String);
        }, 'UNAVAILABLE'),
      );

      test(
        'UNAVAILABLE: archived pharmacist',
        () => expectRefused(() async {
          final p = await product((await pharmacist(archived: true))['id']);
          final v = await variant(p['id']);
          return (v: v['id'] as String, bad: v['id'] as String);
        }, 'UNAVAILABLE'),
      );

      test(
        'UNAVAILABLE: missing variant',
        () => expectRefused(() async {
          final m = be.newId();
          return (v: m, bad: m);
        }, 'UNAVAILABLE'),
      );
    },
  );

  test('card ending 0002 is declined and nothing changes', () async {
    final s = await setup();
    final bad = (await card(TestUser.customerA, last4: '0002'))['id'] as String;
    final id = be.newId();
    await expectLater(
      place(
        a,
        id,
        [
          {'variant_id': s.v, 'qty': 1},
        ],
        s.addr,
        bad,
      ),
      rejects('CARD_DECLINED'),
    );
    expect(await stockOf(s.v), 5);
    expect(await orderCount(id), 0);
  });

  test('banned customer gets BANNED', () async {
    final s = await setup();
    final uid = be.idOf(TestUser.customerA);
    await be.service.from('profiles').update({'is_banned': true}).eq('id', uid);
    final id = be.newId();
    try {
      await expectLater(
        place(
          a,
          id,
          [
            {'variant_id': s.v, 'qty': 1},
          ],
          s.addr,
          s.card,
        ),
        rejects('BANNED'),
      );
    } finally {
      await be.service
          .from('profiles')
          .update({'is_banned': false})
          .eq('id', uid);
    }
    expect(await stockOf(s.v), 5);
    expect(await orderCount(id), 0);
  });

  test(
    'a paid order is still returned on retry after the customer is banned',
    () async {
      final s = await setup();
      final id = be.newId();
      final items = [
        {'variant_id': s.v, 'qty': 1},
      ];
      expect(await place(a, id, items, s.addr, s.card), id);
      final uid = be.idOf(TestUser.customerA);
      await be.service
          .from('profiles')
          .update({'is_banned': true})
          .eq('id', uid);
      try {
        expect(await place(a, id, items, s.addr, s.card), id);
      } finally {
        await be.service
            .from('profiles')
            .update({'is_banned': false})
            .eq('id', uid);
      }
      expect(await orderCount(id), 1);
      expect(await stockOf(s.v), 4);
    },
  );

  test('empty and null items give EMPTY_CART', () async {
    final s = await setup();
    await expectLater(
      place(a, be.newId(), [], s.addr, s.card),
      rejects('EMPTY_CART'),
    );
    await expectLater(
      a.rpc(
        'place_order',
        params: {
          'order_id': be.newId(),
          'items': null,
          'address_id': s.addr,
          'card_id': s.card,
        },
      ),
      rejects('EMPTY_CART'),
    );
  });

  test('malformed items give INVALID_ITEMS and change nothing', () async {
    final s = await setup();
    final good = s.v;
    final bad = <Object?>[
      [{}],
      [null],
      [1],
      [
        {'variant_id': 'not-a-uuid', 'qty': 1},
      ],
      [
        {'variant_id': 5, 'qty': 1},
      ],
      [
        {'variant_id': good},
      ],
      for (final q in [0, -1, 10001, 3000000000, 1.5, '1', null, true])
        [
          {'variant_id': good, 'qty': q},
        ],
      {'variant_id': good, 'qty': 1},
    ];
    for (final items in bad) {
      final id = be.newId();
      await expectLater(
        place(a, id, items, s.addr, s.card),
        rejects('INVALID_ITEMS'),
        reason: '$items',
      );
      expect(await orderCount(id), 0);
    }
    expect(await stockOf(good), 5);
  });

  test('retry of an existing order with items [] returns the order', () async {
    final s = await setup();
    final id = be.newId();
    expect(
      await place(a, id, [
        {'variant_id': s.v, 'qty': 1},
      ], s.addr, s.card),
      id,
    );
    expect(await place(a, id, [], s.addr, s.card), id);
    expect(await orderCount(id), 1);
    expect(await stockOf(s.v), 4);
  });

  test('null order_id gives INVALID_ORDER_ID', () async {
    final s = await setup();
    await expectLater(
      place(
        a,
        null,
        [
          {'variant_id': s.v, 'qty': 1},
        ],
        s.addr,
        s.card,
      ),
      rejects('INVALID_ORDER_ID'),
    );
  });

  test('duplicate variant lines are merged', () async {
    final s = await setup();
    final id = be.newId();
    await place(
      a,
      id,
      [
        {'variant_id': s.v, 'qty': 1},
        {'variant_id': s.v, 'qty': 2},
      ],
      s.addr,
      s.card,
    );
    expect(await stockOf(s.v), 2);
    expect(
      (await be.service.from('order_items').select().eq('order_id', id))
          .single['qty'],
      3,
    );
  });

  test("another customer's address or card is refused", () async {
    final s = await setup();
    final bAddr = (await address(TestUser.customerB))['id'] as String;
    final bCard = (await card(TestUser.customerB))['id'] as String;
    final items = [
      {'variant_id': s.v, 'qty': 1},
    ];
    await expectLater(
      place(a, be.newId(), items, bAddr, s.card),
      refusedWith('ADDRESS_NOT_YOURS'),
    );
    await expectLater(
      place(a, be.newId(), items, s.addr, bCard),
      refusedWith('CARD_NOT_YOURS'),
    );
    expect(await stockOf(s.v), 5);
  });

  test("another customer's order_id is refused", () async {
    final s = await setup();
    final id = be.newId();
    final items = [
      {'variant_id': s.v, 'qty': 1},
    ];
    await place(a, id, items, s.addr, s.card);
    final bAddr = (await address(TestUser.customerB))['id'] as String;
    final bCard = (await card(TestUser.customerB))['id'] as String;
    await expectLater(
      place(b, id, items, bAddr, bCard),
      refusedWith('ORDER_NOT_YOURS'),
    );
    expect(await stockOf(s.v), 4);
  });

  test('anon cannot execute', () async {
    final s = await setup();
    await expectLater(
      place(
        be.anon,
        be.newId(),
        [
          {'variant_id': s.v, 'qty': 1},
        ],
        s.addr,
        s.card,
      ),
      throwsA(
        isA<PostgrestException>().having(
          (e) => e.message,
          'message',
          contains('permission denied for function'),
        ),
      ),
    );
    expect(await stockOf(s.v), 5);
  });
}
