@Tags(['integration'])
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/core/order_status.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_account_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_admin_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_inventory_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:los_pollos_hermanos/models/converters.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../contract/admin_contract.dart';
import '../contract/contract_env.dart';
import 'catalog_seed.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

late SupabaseEnv _env;
late String _customerId;
late String _bannedId;
late String _adminId;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];
final _cartFiles = <String>[];

Future<ContractEnv> _make() async {
  final authDb = await openMemoryDb();
  // Own file: signing in as the Admin mid-test must not wipe the customer's Cart.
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
    inventory: SupabaseInventoryRepository(client),
    admin: SupabaseAdminRepository(client),
  );
}

Future<SupabaseClient> _signedIn(String email) async {
  final client = _env.anon();
  _clients.add(client);
  await client.auth.signInWithPassword(
    email: email,
    password: SeedIds.password,
  );
  return client;
}

/// Signs in as the Customer, puts one 450.00 variant in the Cart and places the Order.
Future<String> _placeOrder(ContractEnv env) async {
  await env.signInAs(SeedIds.customerEmail);
  await env.cart.add(SeedIds.variant450Id);
  final id = const Uuid().v4();
  await env.checkout.placeOrder(
    orderId: id,
    addressId: SeedIds.customerAddressId,
    cardId: SeedIds.goodCardId,
  );
  return id;
}

Future<void> _setStatus(String orderId, String status) =>
    _env.service.from('orders').update({'status': status}).eq('id', orderId);

Future<Map<String, dynamic>> _order(String id) =>
    _env.service.from('orders').select().eq('id', id).single();

Future<void> _setFee(Money fee) => _env.service
    .from('settings')
    .update({'shipping_fee': const MoneyConverter().toJson(fee)})
    .eq('id', 1);

Future<bool> _isBanned(String id) async =>
    (await _env.service
            .from('profiles')
            .select('is_banned')
            .eq('id', id)
            .single())['is_banned']
        as bool;

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  // Orders reference profiles without cascade, so they go before any user could be deleted.
  Future<void> cleanup() async {
    for (final id in [_customerId, _bannedId]) {
      await _env.service.from('reviews').delete().eq('customer_id', id);
      await _env.service.from('orders').delete().eq('customer_id', id);
    }
    await _env.service
        .from('profiles')
        .update({'is_banned': false})
        .eq('id', _customerId);
    await _env.service
        .from('profiles')
        .update({'is_banned': true})
        .eq('id', _bannedId);
    await _setFee(const Money(5000));
    for (final u in await _env.users()) {
      if ((u.email ?? '').startsWith('new.') &&
          u.email!.endsWith('@pollos.test')) {
        await _env.service.auth.admin.deleteUser(u.id);
      }
    }
  }

  setUpAll(() async {
    if (skip != null) return;
    _env = await SupabaseEnv.load();
    _customerId = await _env.ensureUser(SeedIds.customerEmail);
    _bannedId = await _env.ensureUser(SeedIds.bannedEmail);
    _adminId = await _env.ensureUser(SeedIds.adminEmail);
    await _env.service
        .from('profiles')
        .update({'role': 'admin'})
        .eq('id', _adminId);
    await seedCatalog(
      _env,
    ); // also hands a leftover delivered order back to the reviewer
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
    await cleanup();
    await _env.service.from('addresses').upsert([
      address(SeedIds.customerAddressId, _customerId),
      address(SeedIds.bannedAddressId, _bannedId),
    ]);
    await _env.service.from('cards').upsert([
      card(SeedIds.goodCardId, _customerId, '4242'),
      card(SeedIds.declinedCardId, _customerId, '0002'),
      card(SeedIds.bannedCardId, _bannedId, '4242'),
    ]);
  });

  setUp(() async {
    if (skip != null) return;
    await seedCatalog(_env);
    await cleanup();
  });

  tearDownAll(() async {
    if (skip != null) return;
    await cleanup();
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

  group('SupabaseAdminRepository', () {
    adminContract(_make, seedDependent: false);

    test(
      'customers lists real Customers, not the Admin, with order counts',
      () async {
        final env = await _make();
        await _placeOrder(env);
        await env.signInAs(SeedIds.adminEmail);
        final rows = (await env.admin.customers()).items;
        expect(rows.map((c) => c.id), containsAll([_customerId, _bannedId]));
        expect(rows.map((c) => c.id), isNot(contains(_adminId)));
        final me = rows.firstWhere((c) => c.id == _customerId);
        expect(me.email, SeedIds.customerEmail);
        expect(me.orderCount, 1);
        expect(rows.firstWhere((c) => c.id == _bannedId).isBanned, isTrue);
        expect(me.isBanned, isFalse);
      },
    );

    test(
      'customers matches name or email case-insensitively, wildcards literally',
      () async {
        final env = await _make();
        await env.signInAs(SeedIds.adminEmail);
        Future<Iterable<String>> ids(String q) async =>
            (await env.admin.customers(query: q)).items.map((c) => c.id);
        expect(await ids('CUSTOMER@POLLOS'), contains(_customerId));
        expect(await ids('  customer@pollos  '), contains(_customerId));
        expect(await ids('customer@pollos'), isNot(contains(_bannedId)));
        expect(await ids('%'), isEmpty);
        expect(await ids('_'), isEmpty);
        expect(await ids('no-such-customer'), isEmpty);
        final page = await env.admin.customers(page: 5);
        expect(page.items, isEmpty);
        expect(page.hasMore, isFalse);
      },
    );

    test(
      'dashboard counts match the tables and move with order status',
      () async {
        final env = await _make();
        await env.signInAs(SeedIds.adminEmail);
        final d0 = await env.admin.dashboard();
        expect(d0.ordersByStatus.keys, unorderedEquals(OrderStatus.values));
        final customers = await _env.service
            .from('profiles')
            .select('id')
            .eq('role', 'customer');
        expect(d0.customerCount, customers.length);
        final low = await _env.service
            .from('product_variants')
            .select('id')
            .eq('archived', false)
            .lte('stock', 5);
        expect(d0.lowStockCount, low.length);
        final delivered = await _env.service
            .from('orders')
            .select('total')
            .eq('status', 'delivered');
        expect(
          d0.revenue,
          delivered.fold(
            Money.zero,
            (m, r) => m + Money.parse(r['total'] as Object),
          ),
        );

        final a = await _placeOrder(env);
        final b = await _placeOrder(env);
        await env.signInAs(SeedIds.adminEmail);
        final d1 = await env.admin.dashboard();
        expect(
          d1.ordersByStatus[OrderStatus.paid],
          d0.ordersByStatus[OrderStatus.paid]! + 2,
        );
        expect(d1.revenue, d0.revenue);

        await _setStatus(a, 'delivered');
        final d2 = await env.admin.dashboard();
        expect(
          d2.ordersByStatus[OrderStatus.paid],
          d1.ordersByStatus[OrderStatus.paid]! - 1,
        );
        expect(
          d2.ordersByStatus[OrderStatus.delivered],
          d0.ordersByStatus[OrderStatus.delivered]! + 1,
        );
        // 450.00 plus the 50.00 fee.
        expect(d2.revenue, d0.revenue + const Money(50000));

        await _setStatus(b, 'cancelled');
        final d3 = await env.admin.dashboard();
        expect(
          d3.ordersByStatus[OrderStatus.cancelled],
          d0.ordersByStatus[OrderStatus.cancelled]! + 1,
        );
        expect(d3.revenue, d2.revenue);
      },
    );

    test('an order placed before setShippingFee keeps its fee', () async {
      final env = await _make();
      final before = await _placeOrder(env);
      await env.signInAs(SeedIds.adminEmail);
      await env.admin.setShippingFee(const Money(7500));
      final after = await _placeOrder(env);
      expect((await _order(before))['shipping_fee'], 50);
      expect((await _order(after))['shipping_fee'], 75);
    });

    test('setShippingFee rejects a fee above the 100,000.00 cap', () async {
      final env = await _make();
      await env.signInAs(SeedIds.adminEmail);
      await expectLater(
        env.admin.setShippingFee(const Money(100000 * 100 + 1)),
        throwsA(isA<ValidationException>()),
      );
      await env.admin.setShippingFee(const Money(100000 * 100));
      expect(await env.checkout.shippingFee(), const Money(100000 * 100));
    });

    test('setBanned: unknown and malformed ids are Unavailable, an Admin is refused', () async {
      final env = await _make();
      await env.signInAs(SeedIds.adminEmail);
      for (final id in [const Uuid().v4(), 'nope']) {
        await expectLater(
          env.admin.setBanned(id, true),
          throwsA(isA<UnavailableException>()),
        );
      }
      await expectLater(
        env.admin.setBanned(_adminId, true),
        throwsA(isA<PermissionException>()),
      );
      expect(await _isBanned(_adminId), isFalse);
    });

    test(
      'a banned Customer can browse but not order; unbanning restores it',
      () async {
        final env = await _make();
        await env.signInAs(SeedIds.adminEmail);
        await env.admin.setBanned(_customerId, true);
        await env.signInAs(SeedIds.customerEmail);
        expect((await env.auth.watchUser().first)?.isBanned, isTrue);
        expect((await env.catalog.searchProducts()).items, isNotEmpty);
        await env.cart.add(SeedIds.variant450Id);
        final id = const Uuid().v4();
        Future<Object> place() => env.checkout.placeOrder(
          orderId: id,
          addressId: SeedIds.customerAddressId,
          cardId: SeedIds.goodCardId,
        );
        await expectLater(place(), throwsA(isA<BannedException>()));

        await env.signInAs(SeedIds.adminEmail);
        await env.admin.setBanned(_customerId, false);
        await env.signInAs(SeedIds.customerEmail);
        await env.cart.add(SeedIds.variant450Id);
        expect((await place() as dynamic).id, id);
      },
    );

    test('a Customer calling each admin RPC directly is refused and nothing changes', () async {
      final c = await _signedIn(SeedIds.customerEmail);
      final calls = <String, Future<Object?>>{
        'set_ban': c.rpc(
          'set_ban',
          params: {'p_user_id': _bannedId, 'p_banned': false},
        ),
        'set_ban self': c.rpc(
          'set_ban',
          params: {'p_user_id': _customerId, 'p_banned': true},
        ),
        'set_shipping_fee': c.rpc(
          'set_shipping_fee',
          params: {'p_fee': '1.00'},
        ),
        'admin_dashboard': c.rpc('admin_dashboard'),
        'admin_customers': c.rpc(
          'admin_customers',
          params: {'p_query': '', 'p_page': 0},
        ),
      };
      for (final e in calls.entries) {
        await expectLater(
          e.value,
          throwsA(
            isA<PostgrestException>().having((x) => x.code, 'code', '42501'),
          ),
          reason: e.key,
        );
      }
      expect(await _isBanned(_bannedId), isTrue);
      expect(await _isBanned(_customerId), isFalse);
      final fee = await _env.service
          .from('settings')
          .select('shipping_fee')
          .single();
      expect(fee['shipping_fee'], 50);
    });

    test('an anon client cannot call the admin RPCs', () async {
      final anon = _env.anon();
      _clients.add(anon);
      await expectLater(
        anon.rpc('admin_dashboard'),
        throwsA(isA<PostgrestException>()),
      );
    });
  }, skip: skip);
}
