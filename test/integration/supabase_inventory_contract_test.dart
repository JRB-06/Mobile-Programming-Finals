// Run with --concurrency=1 (docs/SETUP.md §11): setUp deletes every non-seed pharmacist and category.
@Tags(['integration'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_account_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_inventory_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_admin_repository.dart';
import 'package:los_pollos_hermanos/models/inventory.dart';
import 'package:los_pollos_hermanos/models/product.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../tool/seed_csv.dart';
import '../contract/contract_env.dart';
import '../contract/inventory_contract.dart';
import 'catalog_seed.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

/// A write RLS filtered to 0 rows: it does not throw, so the test makes it.
class _Blocked implements Exception {
  const _Blocked();
}

late SupabaseEnv _env;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];

Future<(ContractEnv, SupabaseClient)> _makeWithClient() async {
  final db = await openMemoryDb();
  final client = _env.anon();
  final auth = SupabaseAuthRepository(client, db);
  _clients.add(client);
  _repos.add(auth);
  _dbs.add(db);
  final cart = SupabaseCartRepository(client, db);
  return (
    ContractEnv(
      auth: auth,
      catalog: SupabaseCatalogRepository(client, db),
      cart: cart,
      checkout: SupabaseCheckoutRepository(client, db, cart),
      orders: SupabaseOrderRepository(client),
      account: SupabaseAccountRepository(client),
      inventory: SupabaseInventoryRepository(client),
      admin: SupabaseAdminRepository(client),
    ),
    client,
  );
}

Future<ContractEnv> _make() async => (await _makeWithClient()).$1;

/// Deletes pharmacists, categories, products and variants the tests created.
/// Keeps the fixture ids and the demo rows from docs/mock-data (matched by name).
Future<void> _cleanStrays() async {
  final seed = FakeStore.seeded(latency: Duration.zero);
  Future<List<String>> demoIds(String table, String csv, String col) async {
    final names = [
      for (final r in parseCsv(
        File('docs/mock-data/$csv.csv').readAsStringSync(),
      ))
        r[col]!,
    ];
    final rows = await _env.service
        .from(table)
        .select('id')
        .inFilter('name', names);
    return [for (final r in rows) r['id'] as String];
  }

  final demoProducts = await demoIds('products', 'products', 'name');
  final demoVariants = demoProducts.isEmpty
      ? <String>[]
      : [
          for (final r
              in await _env.service
                  .from('product_variants')
                  .select('id')
                  .inFilter('product_id', demoProducts))
            r['id'] as String,
        ];
  Future<void> clean(String table, Iterable<String> keep) =>
      _env.service.from(table).delete().not('id', 'in', '(${keep.join(',')})');
  // Orders (and their reviews) that bought a stray product block its delete. Only the fixture users' orders are
  // deleted, and not ones that also hold a kept product; anyone else's order must fail the suite, not vanish.
  final keepProducts = [...seed.products.keys, ...demoProducts];
  final fixtureUsers = [
    for (final e in [
      SeedIds.customerEmail,
      SeedIds.bannedEmail,
      SeedIds.adminEmail,
    ])
      await _env.ensureUser(e),
  ];
  final strayItems = await _env.service
      .from('order_items')
      .select('id, order_id, orders(customer_id)')
      .not('product_id', 'in', '(${keepProducts.join(',')})');
  final strayOrders = <String>{};
  for (final i in strayItems) {
    final owner = (i['orders'] as Map)['customer_id'];
    if (!fixtureUsers.contains(owner)) {
      throw StateError(
        'Order ${i['order_id']} of non-fixture user $owner holds a stray product; not deleting it.',
      );
    }
    strayOrders.add(i['order_id'] as String);
  }
  if (strayOrders.isNotEmpty) {
    final mixed = await _env.service
        .from('order_items')
        .select('order_id')
        .inFilter('order_id', strayOrders.toList())
        .inFilter('product_id', keepProducts);
    strayOrders.removeAll([for (final i in mixed) i['order_id'] as String]);
    final itemIds = [
      for (final i in strayItems)
        if (strayOrders.contains(i['order_id'])) i['id'] as String,
    ];
    if (itemIds.isNotEmpty) {
      await _env.service
          .from('reviews')
          .delete()
          .inFilter('order_item_id', itemIds);
      await _env.service
          .from('orders')
          .delete()
          .inFilter('id', strayOrders.toList());
    }
  }
  // Products first: they reference pharmacists and categories. Variants and images cascade.
  await clean('products', [...seed.products.keys, ...demoProducts]);
  await clean('product_variants', [...seed.variants.keys, ...demoVariants]);
  await clean('pharmacists', [
    ...seed.pharmacists.keys,
    ...await demoIds('pharmacists', 'pharmacists', 'name'),
  ]);
  await clean('categories', [
    ...seed.categories.keys,
    ...await demoIds('categories', 'categories', 'name'),
  ]);
  await _env.service
      .from('product_images')
      .delete()
      .not('path', 'like', 'http%');
  // Seed images are URLs, so every object in the bucket came from a test.
  final bucket = _env.service.storage.from('product-images');
  for (final folder in await bucket.list()) {
    final files = await bucket.list(path: folder.name);
    if (files.isNotEmpty) {
      await bucket.remove([for (final f in files) '${folder.name}/${f.name}']);
    }
  }
}

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  setUpAll(() async {
    if (skip != null) return;
    _env = await SupabaseEnv.load();
    await _env.ensureUser(SeedIds.customerEmail);
    final adminId = await _env.ensureUser(SeedIds.adminEmail);
    await _env.service
        .from('profiles')
        .update({'role': 'admin'})
        .eq('id', adminId);
  });

  setUp(() async {
    if (skip != null) return;
    await seedCatalog(_env);
    await _cleanStrays();
  });

  tearDownAll(() async {
    if (skip != null) return;
    await _cleanStrays();
    for (final r in _repos) {
      await r.dispose();
    }
    for (final c in _clients) {
      await c.dispose();
    }
    for (final d in _dbs) {
      await d.close();
    }
    await _env.dispose();
  });

  group('SupabaseInventoryRepository', () {
    inventoryPharmacistCategoryContract(_make);
    inventoryProductContract(_make);

    test(
      'archiving a pharmacist hides their products from Customers',
      () async {
        final admin = await _make();
        await admin.signInAs(SeedIds.adminEmail);
        final customer = await _make();
        await customer.signInAs(SeedIds.customerEmail);
        const filter = ProductFilter(pharmacistId: SeedIds.pharmacistId);
        Future<List<String>> ids() async =>
            (await customer.catalog.searchProducts(filter: filter)).items
                .map((p) => p.id)
                .toList();

        expect(await ids(), isNotEmpty);
        await admin.inventory.setPharmacistArchived(SeedIds.pharmacistId, true);
        expect(await ids(), isEmpty);
        await admin.inventory.setPharmacistArchived(
          SeedIds.pharmacistId,
          false,
        );
        expect(await ids(), isNotEmpty);
      },
    );

    test(
      'a Customer cannot write products, variants, images or save_product',
      () async {
        final (env, client) = await _makeWithClient();
        await env.signInAs(SeedIds.customerEmail);
        final seed = FakeStore.seeded(latency: Duration.zero);
        final product = seed.products[SeedIds.unorderedProductId]!;
        final variant = seed.variants.values.firstWhere(
          (v) => v.productId == product.id,
        );
        Future<void> denied(Future<Object?> call) => expectLater(
          call.then(
            (v) => v is List ? (v.isEmpty ? throw const _Blocked() : v) : v,
          ),
          throwsA(anything),
        );
        await denied(
          client.from('products').insert({
            'pharmacist_id': product.pharmacistId,
            'name': 'Sneaky',
          }),
        );
        await denied(
          client
              .from('products')
              .update({'name': 'Hacked'})
              .eq('id', product.id)
              .select(),
        );
        await denied(
          client
              .from('product_variants')
              .update({'stock': 999, 'price': '1.00'})
              .eq('id', variant.id)
              .select(),
        );
        await denied(
          client.from('product_variants').insert({
            'product_id': product.id,
            'purity': 90,
            'size_label': 'x',
            'price': '1.00',
            'stock': 1,
          }),
        );
        await denied(
          client.from('product_images').insert({
            'product_id': product.id,
            'path': 'products/sneaky.jpg',
          }),
        );
        await denied(
          client
              .from('product_images')
              .update({'path': 'x'})
              .eq('product_id', product.id)
              .select(),
        );
        await denied(
          client.rpc(
            'save_product',
            params: {
              'p': {
                'id': product.id,
                'pharmacist_id': product.pharmacistId,
                'name': 'Hacked',
                'variants': [
                  {
                    'id': variant.id,
                    'purity': 90,
                    'size_label': 'x',
                    'price': '1.00',
                    'stock': 999,
                  },
                ],
              },
            },
          ),
        );

        final p = await _env.service
            .from('products')
            .select()
            .eq('id', product.id)
            .single();
        expect(p['name'], product.name);
        final v = await _env.service
            .from('product_variants')
            .select()
            .eq('id', variant.id)
            .single();
        expect(v['stock'], variant.stock);
        expect(Money.parse(v['price'] as Object), variant.price);
        final imgs = await _env.service
            .from('product_images')
            .select('path')
            .eq('product_id', product.id);
        expect(imgs.map((r) => r['path']), unorderedEquals(product.images));
        // Demo rows share the project: check the fixtures are intact and nothing was added.
        final all = await _env.service.from('products').select('id, name');
        expect(
          all.map((r) => r['id']).where(seed.products.containsKey),
          hasLength(seed.products.length),
        );
        expect(
          all.where((r) => ['Sneaky', 'Hacked'].contains(r['name'])),
          isEmpty,
        );
      },
    );

    test('a Customer cannot upload to product-images', () async {
      final (env, client) = await _makeWithClient();
      await env.signInAs(SeedIds.customerEmail);
      await expectLater(
        client.storage
            .from('product-images')
            .uploadBinary(
              '${SeedIds.unorderedProductId}/sneaky.jpg',
              Uint8List(4),
            ),
        throwsA(isA<StorageException>()),
      );
    });

    test(
      'a failed second upload gives PartialSaveException with the first image',
      () async {
        final (env, client) = await _makeWithClient();
        await env.signInAs(SeedIds.adminEmail);
        var calls = 0;
        final real = SupabaseInventoryRepository(client);
        final inventory = SupabaseInventoryRepository(
          client,
          upload: (path, jpeg) async {
            if (++calls == 2) throw StateError('upload failed');
            await client.storage
                .from('product-images')
                .uploadBinary(
                  path,
                  jpeg,
                  fileOptions: const FileOptions(contentType: 'image/jpeg'),
                );
          },
        );
        final dir = Directory.systemTemp.createTempSync('pollos_partial_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final files = [
          for (final n in ['one', 'two'])
            File('${dir.path}/$n.jpg')
              ..writeAsBytesSync(img.encodeJpg(img.Image(width: 8, height: 8))),
        ];
        final before = await real.getProduct(SeedIds.unorderedProductId);
        await expectLater(
          inventory.saveProduct(
            ProductInput(
              id: before.id,
              pharmacistId: before.pharmacistId,
              categoryId: before.categoryId,
              name: 'Partly Saved',
              newImages: files,
            ),
          ),
          throwsA(
            isA<PartialSaveException>()
                .having((e) => e.product.name, 'name', 'Partly Saved')
                .having((e) => e.product.images, 'images', hasLength(2))
                .having(
                  (e) => e.product.images.last,
                  'last',
                  endsWith('one.jpg'),
                ),
          ),
        );
        final after = await real.getProduct(before.id);
        expect(after.name, 'Partly Saved');
        expect(after.images, [...before.images, endsWith('one.jpg')]);
        final stored = await _env.service.storage
            .from('product-images')
            .list(path: before.id);
        expect(stored, hasLength(1));
      },
    );

    test(
      'an undecodable image is a ValidationException and saves nothing',
      () async {
        final env = await _make();
        await env.signInAs(SeedIds.adminEmail);
        final dir = Directory.systemTemp.createTempSync('pollos_bad_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final bad = File('${dir.path}/bad.jpg')..writeAsBytesSync([1, 2, 3, 4]);
        final before = await env.inventory.getProduct(
          SeedIds.unorderedProductId,
        );
        await expectLater(
          env.inventory.saveProduct(
            ProductInput(
              id: before.id,
              pharmacistId: before.pharmacistId,
              name: 'Should Not Save',
              newImages: [bad],
            ),
          ),
          throwsA(
            isA<ValidationException>().having(
              (e) => e.field,
              'field',
              'images',
            ),
          ),
        );
        expect((await env.inventory.getProduct(before.id)).name, before.name);
      },
    );

    test('deleteProduct removes the product Storage objects', () async {
      final env = await _make();
      await env.signInAs(SeedIds.adminEmail);
      final dir = Directory.systemTemp.createTempSync('pollos_del_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final f = File('${dir.path}/pic.jpg')
        ..writeAsBytesSync(img.encodeJpg(img.Image(width: 8, height: 8)));
      final saved = await env.inventory.saveProduct(
        ProductInput(
          pharmacistId: SeedIds.pharmacistIds.first,
          name: 'Short Lived',
          newImages: [f],
        ),
      );
      final bucket = _env.service.storage.from('product-images');
      expect(await bucket.list(path: saved.id), hasLength(1));
      await env.inventory.deleteProduct(saved.id);
      expect(await bucket.list(path: saved.id), isEmpty);
    });

    test('a Customer writing directly changes nothing', () async {
      final (env, client) = await _makeWithClient();
      await env.signInAs(SeedIds.customerEmail);
      await expectLater(
        client.from('pharmacists').insert({
          'name': 'Sneaky',
          'photo_url': 'https://example.test/s.jpg',
        }),
        throwsA(isA<PostgrestException>()),
      );
      await expectLater(
        client.from('categories').insert({'name': 'Sneaky'}),
        throwsA(isA<PostgrestException>()),
      );
      final upd = await client
          .from('pharmacists')
          .update({'name': 'Hacked'})
          .eq('id', SeedIds.pharmacistId)
          .select();
      expect(upd, isEmpty);
      final updC = await client
          .from('categories')
          .update({'name': 'Hacked'})
          .eq('id', SeedIds.unusedCategoryId)
          .select();
      expect(updC, isEmpty);
      await client.from('pharmacists').delete().eq('id', SeedIds.pharmacistId);
      await client
          .from('categories')
          .delete()
          .eq('id', SeedIds.unusedCategoryId);

      final seed = FakeStore.seeded(latency: Duration.zero);
      final ph = await _env.service.from('pharmacists').select();
      // Demo rows share the project: fixtures intact, nothing added.
      expect(
        ph.map((r) => r['id']).where(seed.pharmacists.containsKey),
        unorderedEquals(seed.pharmacists.keys),
      );
      expect(ph.where((r) => r['name'] == 'Sneaky'), isEmpty);
      expect(
        ph.firstWhere((r) => r['id'] == SeedIds.pharmacistId)['name'],
        seed.pharmacists[SeedIds.pharmacistId]!.name,
      );
      final cs = await _env.service.from('categories').select();
      expect(
        cs.map((r) => r['id']).where(seed.categories.containsKey),
        unorderedEquals(seed.categories.keys),
      );
      expect(cs.where((r) => r['name'] == 'Sneaky'), isEmpty);
      expect(
        cs.firstWhere((r) => r['id'] == SeedIds.unusedCategoryId)['name'],
        seed.categories[SeedIds.unusedCategoryId]!.name,
      );
    });
  }, skip: skip);
}
