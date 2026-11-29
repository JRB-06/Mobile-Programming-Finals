import 'dart:convert';
import 'dart:io';

import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'test_backend.dart';

/// PKCE needs somewhere to keep its code verifier; memory keeps nothing on disk.
class MemoryStorage extends GotrueAsyncStorage {
  final _m = <String, String>{};
  @override
  Future<String?> getItem({required String key}) async => _m[key];
  @override
  Future<void> removeItem({required String key}) async => _m.remove(key);
  @override
  Future<void> setItem({required String key, required String value}) async =>
      _m[key] = value;
}

/// The hosted test project, read from env.test.json (git-ignored; holds the service key).
class SupabaseEnv {
  SupabaseEnv._(this.url, this.anonKey, this.service);

  final String url;
  final String anonKey;

  /// Service-role client: bypasses RLS. Only for setup and cleanup.
  final SupabaseClient service;

  static Future<SupabaseEnv> load() async {
    final env = jsonDecode(
      await File(TestBackend.envFile).readAsString(),
    ) as Map<String, dynamic>;
    final url = env['SUPABASE_URL'] as String;
    return SupabaseEnv._(
      url,
      env['SUPABASE_ANON_KEY'] as String,
      SupabaseClient(
        url,
        env['SUPABASE_SERVICE_ROLE_KEY'] as String,
        authOptions: const AuthClientOptions(autoRefreshToken: false),
      ),
    );
  }

  /// A client with no session (the anon role). [url] overrides the project URL.
  SupabaseClient anon({String? url}) => SupabaseClient(
    url ?? this.url,
    anonKey,
    authOptions: AuthClientOptions(
      autoRefreshToken: false,
      pkceAsyncStorage: MemoryStorage(),
    ),
  );

  Future<String> createUser(String email, {required bool confirmed}) async {
    final res = await service.auth.admin.createUser(
      AdminUserAttributes(
        email: email,
        password: SeedIds.password,
        emailConfirm: confirmed,
      ),
    );
    return res.user!.id;
  }

  Future<List<User>> users() => service.auth.admin.listUsers(perPage: 1000);

  /// The id of the user with [email], created (confirmed) when missing.
  Future<String> ensureUser(String email) async {
    for (final u in await users()) {
      if (u.email == email) return u.id;
    }
    return createUser(email, confirmed: true);
  }

  Future<void> dispose() => service.dispose();
}

Future<LocalDb> openMemoryDb() {
  sqfliteFfiInit();
  return LocalDb.open(path: inMemoryDatabasePath, factory: databaseFactoryFfi);
}
