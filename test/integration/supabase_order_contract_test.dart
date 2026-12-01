@Tags(['integration'])
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/repositories.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_account_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:los_pollos_hermanos/models/converters.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contract/contract_env.dart';
import '../contract/order_contract.dart';
import 'catalog_seed.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

late SupabaseEnv _env;
late String _customerId;
late String _bannedId;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];

/// Only setBanned, written with the service key. Replace with
/// SupabaseAdminRepository once issue #18 lands.
class _AdminBan implements AdminRepository {
  @override
  Future<void> setBanned(String userId, bool banned) async {
    await _env.service
        .from('profiles')
        .update({'is_banned': banned})
        .eq('id', userId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('test-only admin');
}

class _NoInventory implements InventoryRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('test-only inventory');
}

Future<ContractEnv> _make() async {
  final authDb = await openMemoryDb();
  final client = _env.anon();
  final auth = SupabaseAuthRepository(client, authDb);
  _clients.add(client);
  _repos.add(auth);
  _dbs.add(authDb);
  final cart = SupabaseCartRepository(client, authDb);
  return ContractEnv(
    auth: auth,
    catalog: SupabaseCatalogRepository(client, authDb),
    cart: cart,
    checkout: SupabaseCheckoutRepository(client, authDb, cart),
    orders: SupabaseOrderRepository(client),
    account: SupabaseAccountRepository(client),
    inventory: _NoInventory(),
    admin: _AdminBan(),
  );
}

String _money(Money m) => const MoneyConverter().toJson(m);

/// The Fake seed's paid, shipped and cancelled orders under the real customer's
/// id, and the delivered one moved over from the reviewer (seedCatalog owns it).
Future<void> _seedOrders() async {
  // Reviews the test customer wrote (the seed's are the reviewer's) would block deleting their items.
  await _env.service.from('reviews').delete().eq('customer_id', _customerId);
  await seedCatalog(_env);
  final s = FakeStore.seeded(latency: Duration.zero);
  final ids = [
    SeedIds.paidOrderId,
    SeedIds.shippedOrderId,
    SeedIds.cancelledOrderId,
  ];
  await _env.service.from('orders').upsert([
    for (final id in ids)
      {
        'id': id,
        'customer_id': _customerId,
        'status': s.orders[id]!.status.name,
        'subtotal': _money(s.orders[id]!.subtotal),
        'shipping_fee': _money(s.orders[id]!.shippingFee),
        'total': _money(s.orders[id]!.total),
        'shipping_address': s.orderAddresses[id]!.toJson(),
        'card_brand': 'visa',
        'card_last4': '4242',
        'created_at': s.orders[id]!.createdAt.toIso8601String(),
        'status_updated_at':
            (s.orders[id]!.statusUpdatedAt ?? s.orders[id]!.createdAt)
                .toIso8601String(),
      },
  ]);
  await _env.service.from('order_items').upsert([
    for (final i in s.orderItems.values)
      if (ids.contains(i.orderId)) i.toJson(),
  ]);
  await _env.service
      .from('orders')
      .update({'customer_id': _customerId})
      .eq('id', SeedIds.deliveredOrderId);
  await _AdminBan().setBanned(_customerId, false);
}

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  // The delivered order's reviews block deleting it: hand it back first.
  Future<void> cleanOrders() async {
    await _env.service.from('reviews').delete().eq('customer_id', _customerId);
    await _env.service
        .from('orders')
        .update({'customer_id': await _env.ensureUser(reviewerEmail)})
        .eq('id', SeedIds.deliveredOrderId);
    for (final id in [_customerId, _bannedId]) {
      await _env.service.from('orders').delete().eq('customer_id', id);
    }
  }

  setUpAll(() async {
    if (skip != null) return;
    _env = await SupabaseEnv.load();
    _customerId = await _env.ensureUser(SeedIds.customerEmail);
    _bannedId = await _env.ensureUser(SeedIds.bannedEmail);
    final adminId = await _env.ensureUser(SeedIds.adminEmail);
    await _env.service
        .from('profiles')
        .update({'role': 'admin'})
        .eq('id', adminId);
    await _env.service
        .from('profiles')
        .update({'is_banned': true})
        .eq('id', _bannedId);
    await seedCatalog(
      _env,
    ); // moves a leftover delivered order back to the reviewer
    await cleanOrders(); // leftovers of an aborted run
  });

  setUp(() async {
    if (skip != null) return;
    await _seedOrders();
  });

  tearDownAll(() async {
    if (skip != null) return;
    await _AdminBan().setBanned(_customerId, false);
    await cleanOrders();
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

  group('SupabaseOrderRepository', () {
    orderContract(_make);

    test('a Customer cannot write reviews except through the RPC', () async {
      final client = _env.anon();
      _clients.add(client);
      await client.auth.signInWithPassword(
        email: SeedIds.customerEmail,
        password: SeedIds.password,
      );
      Future<Map<String, dynamic>> seedRow() => _env.service
          .from('reviews')
          .select()
          .eq('order_item_id', SeedIds.reviewedItemId)
          .single();
      final before = await seedRow();

      await expectLater(
        client.from('reviews').insert({
          'order_item_id': SeedIds.unreviewedDeliveredItemId,
          'product_id': before['product_id'],
          'customer_id': _customerId,
          'variant_label': 'x',
          'rating': 5,
        }),
        throwsA(isA<PostgrestException>()),
      );
      // Revoked privileges raise, so update and delete fail rather than match no rows.
      await expectLater(
        client
            .from('reviews')
            .update({'rating': 1})
            .eq('order_item_id', SeedIds.reviewedItemId),
        throwsA(isA<PostgrestException>()),
      );
      await expectLater(
        client
            .from('reviews')
            .delete()
            .eq('order_item_id', SeedIds.reviewedItemId),
        throwsA(isA<PostgrestException>()),
      );
      expect(await seedRow(), before);
    });
  }, skip: skip);
}
