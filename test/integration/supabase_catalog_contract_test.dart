@Tags(['integration'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_account_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_inventory_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_admin_repository.dart';
import 'package:los_pollos_hermanos/models/product.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contract/catalog_contract.dart';
import '../contract/contract_env.dart';
import 'catalog_seed.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

late SupabaseEnv _env;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];

Future<(ContractEnv, SupabaseClient, LocalDb)> _make() async {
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
    db,
  );
}

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  setUpAll(() async {
    if (skip != null) return;
    _env = await SupabaseEnv.load();
    await seedCatalog(_env);
    // Created when missing, never deleted here: the auth suite owns its lifecycle.
    await _env.ensureUser(SeedIds.customerEmail);
  });

  tearDownAll(() async {
    if (skip != null) return;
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

  group('SupabaseCatalogRepository', () {
    catalogContract(() async => (await _make()).$1);

    test('offline, the same LocalDb serves what was read online', () async {
      final (env, _, db) = await _make();
      await env.signInAs(SeedIds.customerEmail);
      const filter = ProductFilter(sort: ProductSort.priceAsc);
      final products = await env.catalog.searchProducts(filter: filter);
      final categories = await env.catalog.categories();
      final pharmacists = await env.catalog.pharmacists();

      final dead = _env.anon(url: 'http://127.0.0.1:9');
      addTearDown(dead.dispose);
      final offline = SupabaseCatalogRepository(dead, db);
      final again = await offline.searchProducts(filter: filter);
      expect(again.items, products.items);
      expect(again.hasMore, products.hasMore);
      expect(await offline.categories(), categories);
      expect((await offline.pharmacists()).items, pharmacists.items);
      await expectLater(
        offline.getProduct(SeedIds.orderedProductId),
        throwsA(isA<OfflineException>()),
      );
    });
  }, skip: skip);
}
