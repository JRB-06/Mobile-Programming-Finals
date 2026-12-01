@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/repositories.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_account_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_admin_repository.dart';
import 'package:los_pollos_hermanos/models/converters.dart';
import 'package:los_pollos_hermanos/models/inventory.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contract/cart_contract.dart';
import '../contract/contract_env.dart';
import 'catalog_seed.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

late SupabaseEnv _env;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];
final _cartFiles = <String>[];

/// Only what the cart contract needs, as direct table access by the signed-in
/// Admin. Replace with SupabaseInventoryRepository once issue #17 lands.
class _AdminInventory implements InventoryRepository {
  _AdminInventory(this._client);

  final SupabaseClient _client;

  @override
  Future<ManagedProduct> getProduct(String productId) async {
    final p = await _client
        .from('products')
        .select('*, product_variants(*), product_images(path, sort_order)')
        .eq('id', productId)
        .single();
    final images = [...p['product_images'] as List]
      ..sort(
        (a, b) => (a['sort_order'] as int).compareTo(b['sort_order'] as int),
      );
    return ManagedProduct.fromJson({
      ...p,
      'variants': p['product_variants'],
      'images': [for (final i in images) i['path']],
    });
  }

  @override
  Future<ManagedProduct> saveProduct(ProductInput p) async {
    await _client.from('product_variants').upsert([
      for (final v in p.variants)
        {
          'id': v.id,
          'product_id': p.id,
          'purity': v.purity,
          'size_label': v.sizeLabel,
          'price': const MoneyConverter().toJson(v.price),
          'stock': v.stock,
          'archived': v.archived,
        },
    ]);
    return getProduct(p.id!);
  }

  @override
  Future<void> setArchived(String productId, bool archived) async {
    await _client
        .from('products')
        .update({'archived': archived})
        .eq('id', productId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('test-only inventory');
}

Future<ContractEnv> _make() async {
  final authDb = await openMemoryDb();
  // Own database file (in-memory ones are shared by path): signing in as the
  // Admin mid-test must not wipe the customer's Cart.
  final cartPath =
      '${Directory.systemTemp.path}/cart_${_dbs.length}_${DateTime.now().microsecondsSinceEpoch}.db';
  final cartDb = await LocalDb.open(
    path: cartPath,
    factory: databaseFactoryFfi,
  );
  _cartFiles.add(cartPath);
  final client = _env.anon();
  final auth = SupabaseAuthRepository(client, authDb);
  _clients.add(client);
  _repos.add(auth);
  _dbs.addAll([authDb, cartDb]);
  final cart = SupabaseCartRepository(client, cartDb);
  return ContractEnv(
    auth: auth,
    catalog: SupabaseCatalogRepository(client, authDb),
    cart: cart,
    checkout: SupabaseCheckoutRepository(client, cartDb, cart),
    orders: SupabaseOrderRepository(client),
    account: SupabaseAccountRepository(client),
    inventory: _AdminInventory(client),
    admin: SupabaseAdminRepository(client),
  );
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

  // Two tests change stock or archive product 2, so each starts from the seed.
  setUp(() async {
    if (skip == null) await seedCatalog(_env);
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
    for (final p in _cartFiles) {
      await databaseFactoryFfi.deleteDatabase(p);
    }
    await _env.dispose();
  });

  group('SupabaseCartRepository', () {
    cartContract(_make);
  }, skip: skip);
}
