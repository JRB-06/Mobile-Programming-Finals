import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/models/cart.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _a = 'a1111111-1111-4111-8111-111111111111';
const _b = 'b1111111-1111-4111-8111-111111111111';

void main() {
  setUpAll(() => sqfliteFfiInit());

  late LocalDb local;
  late ServerSocket server;
  late SupabaseClient client;
  late SupabaseCartRepository repo;

  setUp(() async {
    local = await LocalDb.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    // A server that hangs up on every connection makes each call a network failure.
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((s) => s.destroy());
    client = SupabaseClient('http://127.0.0.1:${server.port}', 'anon');
    repo = SupabaseCartRepository(client, local);
    await local.db.insert('cached_settings', {'id': 1, 'shipping_fee': 5000});
  });

  tearDown(() async {
    await client.dispose();
    await server.close();
    await local.close();
  });

  String line(String name, {int stock = 5, int price = 45000}) => jsonEncode({
    'product_id': 'p-$name',
    'product_name': name,
    'pharmacist_name': 'Walter',
    'label': '90.0% · 100ml',
    'tier': 'pharma',
    'image_url': null,
    'price': price,
    'stock': stock,
    'unavailable': false,
  });

  Future<void> row(String id, int qty, int at, String? json) => local.db.insert(
    'cart_items',
    {'variant_id': id, 'qty': qty, 'added_at': at, 'line_json': json},
  );

  test(
    'offline watchCart shows stored lines in added order with the cached fee',
    () async {
      await row(_b, 1, 2, line('B', price: 18000));
      await row(_a, 2, 1, line('A'));
      final cart = await repo.watchCart().first;
      expect(cart.lines.map((l) => l.productName), ['A', 'B']);
      expect(cart.quote.subtotal, const Money(108000));
      expect(cart.quote.shippingFee, const Money(5000));
      expect(cart.canCheckout, isTrue);
    },
  );

  test('offline, qty above stored stock shows reducedStock', () async {
    await row(_a, 4, 1, line('A', stock: 2));
    final l = (await repo.watchCart().first).lines.single;
    expect((l.availability as LineReducedStock).max, 2);
  });

  test('a row without line_json is skipped offline', () async {
    await row(_a, 1, 1, null);
    await row(_b, 1, 2, line('B'));
    expect((await repo.watchCart().first).lines.single.productName, 'B');
  });

  test('offline add throws OfflineException', () async {
    await expectLater(repo.add(_a), throwsA(isA<OfflineException>()));
    await expectLater(repo.add('nope'), throwsA(isA<UnavailableException>()));
    await expectLater(
      repo.add(_a, qty: 0),
      throwsA(isA<ValidationException>()),
    );
  });

  test('offline remove and setQty 0 delete the line', () async {
    await row(_a, 1, 1, line('A'));
    await row(_b, 1, 2, line('B'));
    await repo.remove(_a);
    await repo.setQty(_b, 0);
    expect((await repo.watchCart().first).lines, isEmpty);
  });

  test('offline setQty caps at the last-known stock', () async {
    await row(_a, 1, 1, line('A', stock: 3));
    await repo.setQty(_a, 99);
    expect((await repo.watchCart().first).lines.single.qty, 3);
    await repo.setQty('c1111111-1111-4111-8111-111111111111', 2);
    await expectLater(repo.setQty(_a, -1), throwsA(isA<ValidationException>()));
  });

  test('the Cart survives closing and reopening the database', () async {
    final path =
        '${Directory.systemTemp.path}/cart_restart_${DateTime.now().microsecondsSinceEpoch}.db';
    addTearDown(() => databaseFactoryFfi.deleteDatabase(path));
    final first = await LocalDb.open(path: path, factory: databaseFactoryFfi);
    await first.db.insert('cart_items', {
      'variant_id': _a,
      'qty': 2,
      'added_at': 1,
      'line_json': line('A'),
    });
    final before = await SupabaseCartRepository(
      client,
      first,
    ).watchCart().first;
    await first.close();

    final second = await LocalDb.open(path: path, factory: databaseFactoryFfi);
    addTearDown(second.close);
    final again = await SupabaseCartRepository(
      client,
      second,
    ).watchCart().first;
    expect(again.lines.single.qty, 2);
    expect(again, before);
  });

  group('against a stub API', () {
    late HttpServer api;
    var stock = 10;
    var variantsJson = '';

    String variantRow() => jsonEncode([
      {
        'id': _a,
        'product_id': 'p-A',
        'purity': 90.0,
        'size_label': '100ml',
        'price': '450.00',
        'stock': stock,
        'archived': false,
        'products': {
          'id': 'p-A',
          'name': 'A',
          'archived': false,
          'pharmacists': {'name': 'Walter', 'archived': false},
          'product_images': <Object>[],
        },
      },
    ]);

    setUp(() async {
      stock = 10;
      variantsJson = '';
      api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      api.listen((r) {
        r.response.headers.contentType = ContentType.json;
        r.response.write(
          r.uri.path.contains('settings')
              ? '{"shipping_fee":"50.00"}'
              : variantsJson.isEmpty
              ? variantRow()
              : variantsJson,
        );
        r.response.close();
      });
      await client.dispose();
      client = SupabaseClient('http://127.0.0.1:${api.port}', 'anon');
      repo = SupabaseCartRepository(client, local);
    });

    tearDown(() => api.close(force: true));

    test('two concurrent adds of a new variant add up', () async {
      await Future.wait([repo.add(_a, qty: 2), repo.add(_a, qty: 3)]);
      expect((await repo.watchCart().first).lines.single.qty, 5);
    });

    test('concurrent adds on an existing line stay capped at stock', () async {
      stock = 4;
      await repo.add(_a);
      await Future.wait([repo.add(_a, qty: 2), repo.add(_a, qty: 2)]);
      expect((await repo.watchCart().first).lines.single.qty, 4);
    });

    test(
      'a hidden line with corrupt stored data is skipped, not an error',
      () async {
        variantsJson = '[]'; // RLS hides every variant
        await row(_a, 1, 1, 'not json');
        await row(_b, 1, 2, line('B'));
        final cart = await repo.watchCart().first;
        expect(cart.lines.single.productName, 'B');
        expect(cart.lines.single.availability, isA<LineUnavailable>());
      },
    );
  });

  test('remove maps a database failure to an AppException', () async {
    await local.close();
    await expectLater(repo.remove(_a), throwsA(isA<UnknownException>()));
  });

  test('watchCart re-emits after remove', () async {
    await row(_a, 1, 1, line('A'));
    final carts = <Cart>[];
    final sub = repo.watchCart().listen(carts.add);
    await pumpEventQueue();
    await repo.remove(_a);
    await pumpEventQueue();
    await sub.cancel();
    expect(carts.first.lines, hasLength(1));
    expect(carts.last.lines, isEmpty);
  });
}
