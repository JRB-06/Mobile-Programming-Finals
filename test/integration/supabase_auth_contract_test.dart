@Tags(['integration'])
library;

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_account_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_inventory_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_admin_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contract/auth_contract.dart';
import '../contract/contract_env.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

late SupabaseEnv _env;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];

Future<(SupabaseAuthRepository, LocalDb)> _repo() async {
  final db = await openMemoryDb();
  final client = _env.anon();
  final repo = SupabaseAuthRepository(client, db);
  _clients.add(client);
  _repos.add(repo);
  _dbs.add(db);
  return (repo, db);
}

/// Only the users these tests make. Never admin@pollos.test.
final _madeByTests = RegExp(
  r'^(customer|banned|weak|new\..*|unconfirmed\..*)@pollos\.test$',
);

/// Shared with the order and account suites, which leave orders on them.
/// Deleting a profile with orders fails (orders.customer_id has no cascade).
const _seededLogins = {SeedIds.customerEmail, SeedIds.bannedEmail};

Future<ContractEnv> _makeEnv() async {
  final (auth, db) = await _repo();
  final client = _env.anon();
  _clients.add(client);
  final cart = SupabaseCartRepository(client, db);
  return ContractEnv(
    auth: auth,
    catalog: SupabaseCatalogRepository(client, db),
    cart: cart,
    checkout: SupabaseCheckoutRepository(client, db, cart),
    orders: SupabaseOrderRepository(client),
    account: SupabaseAccountRepository(client),
    inventory: SupabaseInventoryRepository(client),
    admin: SupabaseAdminRepository(client),
  );
}

Future<List<User>> _testUsers({bool Function(String email)? where}) async {
  final users = await _env.users();
  return users
      .where((u) => (where ?? _madeByTests.hasMatch)(u.email ?? ''))
      .toList();
}

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  setUpAll(() async {
    if (skip != null) return;
    _env = await SupabaseEnv.load();
    final customerId = await _env.ensureUser(SeedIds.customerEmail);
    await _env.service
        .from('profiles')
        .update({'is_banned': false})
        .eq('id', customerId);
    final bannedId = await _env.ensureUser(SeedIds.bannedEmail);
    await _env.service
        .from('profiles')
        .update({'is_banned': true})
        .eq('id', bannedId);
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
    final own = await _testUsers(
      where: (e) => _madeByTests.hasMatch(e) && !_seededLogins.contains(e),
    );
    for (final u in own) {
      await _env.service.auth.admin.deleteUser(u.id);
    }
    await _env.dispose();
  });

  group('SupabaseAuthRepository', () {
    authContract(_makeEnv);

    test('an unconfirmed user gets EmailNotConfirmedException', () async {
      final email =
          'unconfirmed.${DateTime.now().microsecondsSinceEpoch}@pollos.test';
      await _env.createUser(email, confirmed: false);
      final (auth, _) = await _repo();
      await expectLater(
        auth.signIn(email, SeedIds.password),
        throwsA(isA<EmailNotConfirmedException>()),
      );
    });

    test('watchUser re-emits when is_banned changes', () async {
      final (auth, _) = await _repo();
      await auth.signIn(SeedIds.customerEmail, SeedIds.password);
      addTearDown(auth.signOut);
      final id = (await _testUsers(where: (e) => e == SeedIds.customerEmail))
          .single
          .id;
      Future<void> setBanned(bool v) =>
          _env.service.from('profiles').update({'is_banned': v}).eq('id', id);
      addTearDown(() => setBanned(false));

      final it = StreamIterator(auth.watchUser());
      addTearDown(it.cancel);
      const wait = Duration(seconds: 15);
      // The first emission is the current state: the stream is attached.
      expect(await it.moveNext().timeout(wait), isTrue);
      expect(it.current?.isBanned, isFalse);
      // The first emission can precede the realtime join, so repeat the update
      // until the stream reports it (an update to the same value still fires).
      final next = it.moveNext();
      var seen = false;
      unawaited(next.then((_) => seen = true));
      final clock = Stopwatch()..start();
      while (!seen && clock.elapsed < wait) {
        await setBanned(true);
        await Future<void>.delayed(const Duration(seconds: 2));
      }
      expect(await next.timeout(const Duration(seconds: 1)), isTrue);
      expect(it.current?.isBanned, isTrue);
    });

    test('switching users emits null before the new user', () async {
      final (auth, _) = await _repo();
      await auth.signIn(SeedIds.customerEmail, SeedIds.password);
      addTearDown(auth.signOut);
      final it = StreamIterator(auth.watchUser());
      addTearDown(it.cancel);
      const wait = Duration(seconds: 15);
      expect(await it.moveNext().timeout(wait), isTrue);
      expect(it.current?.email, SeedIds.customerEmail);
      await auth.signIn(SeedIds.bannedEmail, SeedIds.password);
      expect(await it.moveNext().timeout(wait), isTrue);
      expect(it.current, isNull);
      expect(await it.moveNext().timeout(wait), isTrue);
      expect(it.current?.email, SeedIds.bannedEmail);
    });

    test('signOut empties the LocalDb', () async {
      final (auth, db) = await _repo();
      await db.db.execute('CREATE TABLE t (v TEXT)');
      await db.db.insert('t', {'v': 'x'});
      await auth.signIn(SeedIds.customerEmail, SeedIds.password);
      await auth.signOut();
      expect(await db.db.query('t'), isEmpty);
    });
  }, skip: skip);
}
