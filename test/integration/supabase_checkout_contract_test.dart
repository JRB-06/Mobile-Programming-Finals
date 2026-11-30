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
import 'package:los_pollos_hermanos/models/converters.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/models/inventory.dart';
import 'package:los_pollos_hermanos/models/order.dart';
import 'package:los_pollos_hermanos/models/account.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../contract/cart_contract.dart';
import '../contract/checkout_contract.dart';
import '../contract/contract_env.dart';
import 'catalog_seed.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

late SupabaseEnv _env;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];
final _cartFiles = <String>[];

/// Only what the checkout contract needs, as direct table access by the signed-in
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

/// Only OrderRepository.get, read as the signed-in Customer. Replace with
/// SupabaseOrderRepository once issue #14 lands.
class _Orders implements OrderRepository {
  _Orders(this._client);

  final SupabaseClient _client;

  @override
  Future<OrderDetail> get(String orderId) async {
    final o = await _client
        .from('orders')
        .select('*, order_items(*)')
        .eq('id', orderId)
        .single();
    return OrderDetail(
      order: Order.fromJson(o),
      items: [
        for (final i in o['order_items'] as List)
          OrderItem.fromJson(i as Map<String, dynamic>),
      ],
      shippingAddress: Address.fromJson(
        o['shipping_address'] as Map<String, dynamic>,
      ),
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('test-only orders');
}

/// Only setShippingFee, written with the service key (settings is Admin-only
/// by RLS). Replace with SupabaseAdminRepository once issue #18 lands.
class _AdminFee implements AdminRepository {
  @override
  Future<void> setShippingFee(Money fee) async {
    await _env.service
        .from('settings')
        .update({'shipping_fee': const MoneyConverter().toJson(fee)})
        .eq('id', 1);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('test-only admin');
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
    orders: _Orders(client),
    account: SupabaseAccountRepository(client),
    inventory: _AdminInventory(client),
    admin: _AdminFee(),
  );
}

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  // orders reference profiles without cascade, which would block the auth suite deleting these users.
  Future<void> deleteOrders() async {
    for (final e in [SeedIds.customerEmail, SeedIds.bannedEmail]) {
      await _env.service
          .from('orders')
          .delete()
          .eq('customer_id', await _env.ensureUser(e));
    }
  }

  setUpAll(() async {
    if (skip != null) return;
    _env = await SupabaseEnv.load();
    await _env.ensureUser(SeedIds.customerEmail);
    final adminId = await _env.ensureUser(SeedIds.adminEmail);
    await _env.service
        .from('profiles')
        .update({'role': 'admin'})
        .eq('id', adminId);
    final bannedId = await _env.ensureUser(SeedIds.bannedEmail);
    await _env.service
        .from('profiles')
        .update({'is_banned': true})
        .eq('id', bannedId);
    final customerId = await _env.ensureUser(SeedIds.customerEmail);
    Map<String, dynamic> address(String id, String userId) => {
      'id': id,
      'user_id': userId,
      'label': 'Home',
      'line1': '1 Main St',
      'city': 'Manila',
      'province': 'NCR',
      'postal_code': '1000',
      'is_default': true,
    };
    Map<String, dynamic> card(String id, String userId, String last4) => {
      'id': id,
      'user_id': userId,
      'brand': 'visa',
      'last4': last4,
      'exp_month': 12,
      'exp_year': 2030,
    };
    // An aborted order suite can leave the delivered order (with reviews) on the
    // customer and the customer banned; seedCatalog moves it back.
    await seedCatalog(_env);
    await _env.service
        .from('profiles')
        .update({'is_banned': false})
        .eq('id', customerId);
    await deleteOrders(); // leftovers of an aborted run
    await _env.service.from('addresses').upsert([
      address(SeedIds.customerAddressId, customerId),
      address(SeedIds.bannedAddressId, bannedId),
    ]);
    await _env.service.from('cards').upsert([
      card(SeedIds.goodCardId, customerId, '4242'),
      card(SeedIds.declinedCardId, customerId, '0002'),
      card(SeedIds.bannedCardId, bannedId, '4242'),
    ]);
  });

  Future<void> resetFee() => _AdminFee().setShippingFee(const Money(5000));

  // Tests change stock, archive product 2 and change the fee: each starts from the seed.
  setUp(() async {
    if (skip != null) return;
    await seedCatalog(_env);
    await resetFee();
  });

  tearDownAll(() async {
    if (skip != null) return;
    await resetFee();
    await deleteOrders();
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

  group('SupabaseCheckoutRepository', () {
    checkoutContract(_make);
  }, skip: skip);

  group('SupabaseCheckoutRepository retry', () {
    final newId = const Uuid().v4;
    Future<Order> place(ContractEnv env, String id) => env.checkout.placeOrder(
      orderId: id,
      addressId: SeedIds.customerAddressId,
      cardId: SeedIds.goodCardId,
    );

    test('a retry with an empty cart returns the existing Order', () async {
      final env = await customerEnv(_make);
      await env.cart.add(SeedIds.variant450Id);
      final id = newId();
      final first = await place(env, id);
      expect((await env.cart.watchCart().first).lines, isEmpty);
      expect(await place(env, id), first);
    });
  }, skip: skip);
}
