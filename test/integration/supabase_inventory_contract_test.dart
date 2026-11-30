// Run with --concurrency=1 (docs/SETUP.md §11): setUp deletes every non-seed pharmacist and category.
@Tags(['integration'])
library;

import 'package:flutter_test/flutter_test.dart';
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
import 'package:los_pollos_hermanos/data/supabase/supabase_repositories.dart';
import 'package:los_pollos_hermanos/models/product.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contract/contract_env.dart';
import '../contract/inventory_contract.dart';
import 'catalog_seed.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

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
      admin: SupabaseAdminRepository(),
    ),
    client,
  );
}

Future<ContractEnv> _make() async => (await _makeWithClient()).$1;

/// Deletes pharmacists and categories the tests created; the catalog suite asserts exact seed ids.
Future<void> _cleanStrays() async {
  final seed = FakeStore.seeded(latency: Duration.zero);
  Future<void> clean(String table, Iterable<String> keep) =>
      _env.service.from(table).delete().not('id', 'in', '(${keep.join(',')})');
  await clean('pharmacists', seed.pharmacists.keys);
  await clean('categories', seed.categories.keys);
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
      expect(ph.map((r) => r['id']), unorderedEquals(seed.pharmacists.keys));
      expect(
        ph.firstWhere((r) => r['id'] == SeedIds.pharmacistId)['name'],
        seed.pharmacists[SeedIds.pharmacistId]!.name,
      );
      final cs = await _env.service.from('categories').select();
      expect(cs.map((r) => r['id']), unorderedEquals(seed.categories.keys));
      expect(
        cs.firstWhere((r) => r['id'] == SeedIds.unusedCategoryId)['name'],
        seed.categories[SeedIds.unusedCategoryId]!.name,
      );
    });
  }, skip: skip);
}
