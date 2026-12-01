import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/core/tier.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/models/category.dart';
import 'package:los_pollos_hermanos/models/page.dart';
import 'package:los_pollos_hermanos/models/pharmacist.dart';
import 'package:los_pollos_hermanos/models/product.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _id = '11111111-1111-1111-1111-111111111111';

/// A PostgREST body for each table the detail and review reads hit.
String _stubBody(String table) => jsonEncode(switch (table) {
  'product_cards' => {
    'id': _id,
    'name': 'Blue',
    'pharmacist_id': 'ph1',
    'pharmacist_name': 'Walter',
    'pharmacist_photo_url': 'u',
    'min_price': 450,
    'max_price': '900.50',
    'best_tier': 'blue_sky',
    'in_stock': true,
    'rating': 4,
    'review_count': 1,
    'tiers': ['blue_sky'],
  },
  'products' => {
    'description': 'd',
    'product_images': <Object>[],
    'product_variants': <Object>[],
  },
  _ => [
    {
      'id': 'r1',
      'product_id': _id,
      'rating': 5,
      'comment': 'ok',
      'variant_label': null,
      'created_at': '2026-01-01T00:00:00Z',
    },
  ],
});

void main() {
  setUpAll(() => sqfliteFfiInit());

  late LocalDb local;
  late ServerSocket server;
  late SupabaseClient client;
  late SupabaseCatalogRepository repo;

  setUp(() async {
    local = await LocalDb.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    // A server that hangs up on every connection makes each call a network failure.
    // (A closed port also fails, but Windows takes 2s to refuse.)
    server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((s) => s.destroy());
    client = SupabaseClient('http://127.0.0.1:${server.port}', 'anon');
    repo = SupabaseCatalogRepository(client, local);
  });

  tearDown(() async {
    await client.dispose();
    await server.close();
    await local.close();
  });

  Future<void> cachePage(
    String table,
    String key,
    List<Map<String, dynamic>> items,
  ) => local.db.insert(table, {
    'key': key,
    'json': jsonEncode({'items': items, 'has_more': true}),
    'cached_at': 0,
  });

  test('with an empty cache every method is offline', () async {
    for (final call in <Future<Object?> Function()>[
      () => repo.pharmacists(),
      () => repo.searchProducts(),
      () => repo.categories(),
      () => repo.getProduct(_id),
      () => repo.productReviews(_id),
    ]) {
      await expectLater(call(), throwsA(isA<OfflineException>()));
    }
  });

  test('cached pages come back when offline', () async {
    const ph = Pharmacist(id: 'ph1', name: 'Walter', photoUrl: 'u');
    const card = ProductCard(
      id: 'p1',
      name: 'Blue',
      pharmacistId: 'ph1',
      pharmacistName: 'Walter',
      minPrice: Money(45000),
      maxPrice: Money(90000),
      bestTier: Tier.blueSky,
      inStock: true,
      rating: 4.5,
      reviewCount: 2,
    );
    const filter = ProductFilter(tier: Tier.blueSky);
    await cachePage(
      'cached_pharmacists',
      catalogCacheKey('pharmacists', ' w ', null, 0),
      [ph.toJson()],
    );
    await cachePage(
      'cached_product_cards',
      catalogCacheKey('products', 'blue', filter, 1),
      [card.toJson()],
    );
    await local.db.insert('cached_categories', {
      'id': 'c1',
      'json': jsonEncode(const Category(id: 'c1', name: 'Pain').toJson()),
    });

    final phs = await repo.pharmacists(query: 'w');
    expect(phs.items, [ph]);
    expect(phs.hasMore, isTrue);
    final cards = await repo.searchProducts(
      query: 'blue',
      filter: filter,
      page: 1,
    );
    expect(cards.items, [card]);
    expect(cards.page, 1);
    expect((await repo.categories()).single.name, 'Pain');
  });

  test('a different query, filter or page misses the cache', () async {
    await cachePage(
      'cached_pharmacists',
      catalogCacheKey('pharmacists', 'w', null, 0),
      [],
    );
    await cachePage(
      'cached_product_cards',
      catalogCacheKey('products', '', const ProductFilter(), 0),
      [],
    );
    await expectLater(
      repo.pharmacists(query: 'x'),
      throwsA(isA<OfflineException>()),
    );
    await expectLater(
      repo.pharmacists(query: 'w', page: 1),
      throwsA(isA<OfflineException>()),
    );
    await expectLater(
      repo.searchProducts(
        filter: const ProductFilter(sort: ProductSort.rating),
      ),
      throwsA(isA<OfflineException>()),
    );
    await expectLater(
      repo.searchProducts(page: 1),
      throwsA(isA<OfflineException>()),
    );
  });

  test('open creates the cache tables and clearAll empties them', () async {
    await local.db.insert('cached_categories', {'id': 'c', 'json': '{}'});
    await local.db.insert('cached_product_details', {'id': 'p', 'json': '{}'});
    await local.db.insert('cached_reviews', {
      'key': 'k',
      'json': '{}',
      'cached_at': 0,
    });
    await local.clearAll();
    for (final t in [
      'cached_product_cards',
      'cached_pharmacists',
      'cached_categories',
      'cached_product_details',
      'cached_reviews',
    ]) {
      expect(await local.db.query(t), isEmpty, reason: t);
    }
  });

  test('pharmacistOrFilter escapes quotes, backslashes and LIKE wildcards', () {
    expect(
      pharmacistOrFilter(r' a,(b)"c\d%e_f*g '),
      r'name.ilike."%a,(b)\"c\\\\d\\%e\\_f_g%",specialty.ilike."%a,(b)\"c\\\\d\\%e\\_f_g%"',
    );
  });

  test(
    'offline with an expired access token a read still reaches the cache',
    () async {
      // The access token must be a JWT: Session reads its expiry from the token's exp claim.
      String part(Map<String, Object> m) =>
          base64Url.encode(utf8.encode(jsonEncode(m))).replaceAll('=', '');
      final exp = DateTime.now().millisecondsSinceEpoch ~/ 1000 - 60;
      await client.auth.setInitialSession(
        jsonEncode({
          'access_token':
              '${part({'alg': 'HS256'})}.${part({'exp': exp, 'sub': 'u'})}.sig',
          'refresh_token': 'r',
          'token_type': 'bearer',
          'expires_in': 3600,
          'user': {
            'id': 'u',
            'aud': 'authenticated',
            'app_metadata': <String, dynamic>{},
            'user_metadata': <String, dynamic>{},
            'created_at': '2020-01-01T00:00:00Z',
          },
        }),
      );
      expect(client.auth.currentSession!.isExpired, isTrue);
      await cachePage(
        'cached_pharmacists',
        catalogCacheKey('pharmacists', '', null, 0),
        [const Pharmacist(id: 'ph1', name: 'Walter', photoUrl: 'u').toJson()],
      );
      expect((await repo.pharmacists()).items.single.name, 'Walter');
    },
  );

  test('a corrupt cache row is a miss, not a raw error', () async {
    await local.db.insert('cached_pharmacists', {
      'key': catalogCacheKey('pharmacists', '', null, 0),
      'json': jsonEncode({
        'items': [
          {'bad': 1},
        ],
        'has_more': 'yes',
      }),
      'cached_at': 0,
    });
    await local.db.insert('cached_categories', {'id': 'c', 'json': 'not json'});
    await expectLater(repo.pharmacists(), throwsA(isA<OfflineException>()));
    await expectLater(repo.categories(), throwsA(isA<OfflineException>()));
  });

  test(
    'a product id that is not a uuid is unavailable without a request',
    () async {
      await server.close();
      await expectLater(
        repo.getProduct('nope'),
        throwsA(isA<UnavailableException>()),
      );
      await expectLater(
        repo.productReviews('nope'),
        throwsA(isA<UnavailableException>()),
      );
    },
  );

  test('a failed cache write still returns the fetched data', () async {
    final api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => api.close(force: true));
    api.listen((r) {
      r.response.headers.contentType = ContentType.json;
      r.response.write('[{"id":"c1","name":"Pain","icon":null}]');
      r.response.close();
    });
    final c = SupabaseClient('http://127.0.0.1:${api.port}', 'anon');
    addTearDown(c.dispose);
    await local.close(); // every cache write now throws
    final cats = await SupabaseCatalogRepository(c, local).categories();
    expect(cats.single.name, 'Pain');
  });

  test('generated fromJson takes PostgREST numbers and extra columns', () {
    final card = ProductCard.fromJson({
      'id': 'p',
      'name': 'n',
      'pharmacist_id': 'ph',
      'pharmacist_name': 'W',
      'min_price': 450,
      'max_price': '900.50',
      'best_tier': 'blue_sky',
      'in_stock': true,
      'rating': 4,
      'review_count': 3,
      'tiers': ['blue_sky'],
    });
    expect(card.rating, 4.0);
    expect(card.reviewCount, 3);
    final detail = ProductDetail.fromJson({
      'id': 'p',
      'name': 'n',
      'pharmacist_id': 'ph',
      'pharmacist_name': 'W',
      'min_price': 450,
      'max_price': 450,
      'best_tier': 'street',
      'in_stock': true,
      'pharmacist_photo_url': 'u',
      'description': 'd',
      'images': ['a'],
      'variants': <Object>[],
    });
    expect(detail.pharmacistPhotoUrl, 'u');
  });

  test('upgrading a v2 database adds the detail and review caches', () async {
    final path =
        '${Directory.systemTemp.path}/v2_${DateTime.now().microsecondsSinceEpoch}.db';
    addTearDown(() => databaseFactoryFfi.deleteDatabase(path));
    final v3 = await LocalDb.open(path: path, factory: databaseFactoryFfi);
    await v3.db.execute('DROP TABLE cached_product_details');
    await v3.db.execute('DROP TABLE cached_reviews');
    await v3.db.execute('PRAGMA user_version = 2');
    await v3.close();

    final up = await LocalDb.open(path: path, factory: databaseFactoryFfi);
    addTearDown(up.close);
    expect(await up.db.query('cached_product_details'), isEmpty);
    expect(await up.db.query('cached_reviews'), isEmpty);
  });

  group('product detail and reviews', () {
    late HttpServer api;
    late SupabaseClient apiClient;
    late SupabaseCatalogRepository apiRepo;
    var online = true;
    var status = 200;

    setUp(() async {
      online = true;
      status = 200;
      api = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      api.listen((req) async {
        if (!online) {
          // Drop the connection, as a lost network would.
          final socket = await req.response.detachSocket(writeHeaders: false);
          socket.destroy();
          return;
        }
        req.response.statusCode = status;
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          status == 200
              ? _stubBody(req.uri.pathSegments.last)
              : '{"msg":"boom"}',
        );
        await req.response.close();
      });
      apiClient = SupabaseClient('http://127.0.0.1:${api.port}', 'anon');
      apiRepo = SupabaseCatalogRepository(apiClient, local);
    });

    tearDown(() async {
      await apiClient.dispose();
      await api.close(force: true);
    });

    test('the last read comes back when the network then fails', () async {
      final detail = await apiRepo.getProduct(_id);
      final reviews = await apiRepo.productReviews(_id);
      online = false;
      expect(await apiRepo.getProduct(_id), detail);
      expect((await apiRepo.productReviews(_id)).items, reviews.items);
    });

    test('a page or product that was never read is still offline', () async {
      await apiRepo.productReviews(_id);
      online = false;
      await expectLater(
        apiRepo.productReviews(_id, page: 1),
        throwsA(isA<OfflineException>()),
      );
      await expectLater(
        apiRepo.getProduct('22222222-2222-2222-2222-222222222222'),
        throwsA(isA<OfflineException>()),
      );
    });

    test('a server error is not replaced by the cache', () async {
      await apiRepo.getProduct(_id);
      await apiRepo.productReviews(_id);
      status = 500;
      await expectLater(
        apiRepo.getProduct(_id),
        throwsA(isA<UnknownException>()),
      );
      await expectLater(
        apiRepo.productReviews(_id),
        throwsA(isA<UnknownException>()),
      );
    });
  });

  test('pageSize is shared with the Fakes', () => expect(pageSize, 20));
}
