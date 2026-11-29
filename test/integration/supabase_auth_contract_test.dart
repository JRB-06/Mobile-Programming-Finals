@Tags(['integration'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_repositories.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contract/auth_contract.dart';
import '../contract/contract_env.dart';
import 'test_backend.dart';

/// PKCE needs somewhere to keep its code verifier; memory keeps nothing on disk.
class _MemoryStorage extends GotrueAsyncStorage {
  final _m = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _m[key];
  @override
  Future<void> removeItem({required String key}) async => _m.remove(key);
  @override
  Future<void> setItem({required String key, required String value}) async =>
      _m[key] = value;
}

late String _url;
late String _anonKey;
late SupabaseClient _service;

SupabaseClient _anon() => SupabaseClient(
  _url,
  _anonKey,
  authOptions: AuthClientOptions(
    autoRefreshToken: false,
    pkceAsyncStorage: _MemoryStorage(),
  ),
);

final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];

Future<(SupabaseAuthRepository, LocalDb)> _repo() async {
  sqfliteFfiInit();
  final db = await LocalDb.open(
    path: inMemoryDatabasePath,
    factory: databaseFactoryFfi,
  );
  final client = _anon();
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

Future<ContractEnv> _makeEnv() async {
  final (auth, _) = await _repo();
  return ContractEnv(
    auth: auth,
    catalog: SupabaseCatalogRepository(),
    cart: SupabaseCartRepository(),
    checkout: SupabaseCheckoutRepository(),
    orders: SupabaseOrderRepository(),
    account: SupabaseAccountRepository(),
    inventory: SupabaseInventoryRepository(),
    admin: SupabaseAdminRepository(),
  );
}

Future<List<User>> _testUsers({bool Function(String email)? where}) async {
  final users = await _service.auth.admin.listUsers(perPage: 1000);
  return users
      .where((u) => (where ?? _madeByTests.hasMatch)(u.email ?? ''))
      .toList();
}

Future<String> _createUser(String email, {required bool confirmed}) async {
  final res = await _service.auth.admin.createUser(
    AdminUserAttributes(
      email: email,
      password: SeedIds.password,
      emailConfirm: confirmed,
    ),
  );
  return res.user!.id;
}

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  setUpAll(() async {
    if (skip != null) return;
    final env =
        jsonDecode(await File(TestBackend.envFile).readAsString())
            as Map<String, dynamic>;
    _url = env['SUPABASE_URL'] as String;
    _anonKey = env['SUPABASE_ANON_KEY'] as String;
    _service = SupabaseClient(
      _url,
      env['SUPABASE_SERVICE_ROLE_KEY'] as String,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    const seeded = {SeedIds.customerEmail, SeedIds.bannedEmail};
    for (final u in await _testUsers(where: seeded.contains)) {
      await _service.auth.admin.deleteUser(u.id);
    }
    await _createUser(SeedIds.customerEmail, confirmed: true);
    final bannedId = await _createUser(SeedIds.bannedEmail, confirmed: true);
    await _service.from('profiles').update({'is_banned': true}).eq('id', bannedId);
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
    for (final u in await _testUsers()) {
      await _service.auth.admin.deleteUser(u.id);
    }
    await _service.dispose();
  });

  group('SupabaseAuthRepository', () {
    authContract(_makeEnv);

    test('an unconfirmed user gets EmailNotConfirmedException', () async {
      final email = 'unconfirmed.${DateTime.now().microsecondsSinceEpoch}@pollos.test';
      await _createUser(email, confirmed: false);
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
      final id = (await _testUsers(where: (e) => e == SeedIds.customerEmail)).single.id;
      Future<void> setBanned(bool v) =>
          _service.from('profiles').update({'is_banned': v}).eq('id', id);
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
