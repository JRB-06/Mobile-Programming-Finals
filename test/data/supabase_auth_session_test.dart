import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// The URL is unreachable: every network call fails, so these tests show how
// the adapter behaves offline. Sessions are planted without a network call.
String _session(String id) => jsonEncode({
  'access_token': 'a.b.c',
  'refresh_token': 'r',
  'token_type': 'bearer',
  'expires_in': 3600,
  'expires_at': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 3600,
  'user': {
    'id': id,
    'aud': 'authenticated',
    'email': '$id@pollos.test',
    'app_metadata': <String, dynamic>{},
    'user_metadata': <String, dynamic>{},
    'created_at': '2020-01-01T00:00:00Z',
  },
});

void main() {
  late SupabaseClient client;
  late LocalDb db;
  late SupabaseAuthRepository repo;

  setUp(() async {
    sqfliteFfiInit();
    db = await LocalDb.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
    await db.db.execute('CREATE TABLE t (v TEXT)');
    await db.db.insert('t', {'v': 'x'});
    client = SupabaseClient(
      'http://localhost:1',
      'anon',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    repo = SupabaseAuthRepository(client, db);
  });

  tearDown(() async {
    await repo.dispose();
    await client.dispose();
    await db.close();
  });

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 100));

  test('offline signOut still succeeds and clears LocalDb', () async {
    await client.auth.recoverSession(_session('a'));
    await repo.signOut();
    expect(client.auth.currentSession, isNull);
    expect(await db.db.query('t'), isEmpty);
  });

  test('signOut swallows a server error once the local session is gone', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((req) {
      req.response
        ..statusCode = 500
        ..write('{"msg":"boom"}')
        ..close();
    });
    final c = SupabaseClient(
      'http://${server.address.host}:${server.port}',
      'anon',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    addTearDown(c.dispose);
    final r = SupabaseAuthRepository(c, db);
    addTearDown(r.dispose);
    await c.auth.recoverSession(_session('a'));
    await r.signOut();
    expect(c.auth.currentSession, isNull);
  });

  test('LocalDb is kept on first sign-in and cleared when the user changes', () async {
    await client.auth.recoverSession(_session('a'));
    await settle();
    expect(await db.db.query('t'), isNotEmpty);
    await client.auth.recoverSession(_session('b'));
    await settle();
    expect(await db.db.query('t'), isEmpty);
  });

  test('LocalDb is cleared when the session ends outside signOut()', () async {
    await client.auth.recoverSession(_session('a'));
    await client.auth.signOut(scope: SignOutScope.local).catchError((_) {});
    await settle();
    expect(await db.db.query('t'), isEmpty);
  });

  test('an offline cold start with a saved session ends in an AppException', () async {
    await client.auth.recoverSession(_session('a'));
    await expectLater(
      repo.watchUser(),
      emitsError(isA<AppException>()),
    ).timeout(const Duration(seconds: 20));
  });
}
