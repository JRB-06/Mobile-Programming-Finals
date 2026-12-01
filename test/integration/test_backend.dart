import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

/// The three fixture users. The Admin is made with the service key, not by signup.
enum TestUser { customerA, customerB, admin }

/// Integration fixture for the hosted Supabase test project.
///
/// Reads [envFile] (git-ignored, holds the service key). Tests that need it should skip
/// when [hasEnvFile] is false.
class TestBackend {
  TestBackend._(
    this._url,
    this._anonKey,
    this.service,
    this._ids,
    this._emails,
    this._run,
  );

  static const envFile = 'env.test.json';
  static const _password = 'test-pass-1234!';
  static bool get hasEnvFile => File(envFile).existsSync();

  final String _url;
  final String _anonKey;

  /// Service-role client: bypasses RLS. Only for setup, cleanup and snapshots.
  final SupabaseClient service;
  final Map<TestUser, String> _ids;
  final Map<TestUser, String> _emails;
  final String _run;
  final _rows = <(String, String)>[];
  final _extraUsers = <String>[];
  final _objects = <(String, String)>[];
  final _clients = <TestUser, SupabaseClient>{};

  static Future<TestBackend> create() async {
    final env =
        jsonDecode(await File(envFile).readAsString()) as Map<String, dynamic>;
    final url = env['SUPABASE_URL'] as String;
    final anonKey = env['SUPABASE_ANON_KEY'] as String;
    final serviceKey = env['SUPABASE_SERVICE_ROLE_KEY'] as String;
    final service = SupabaseClient(
      url,
      serviceKey,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );

    final run = Random.secure().nextInt(1 << 32).toRadixString(16);
    final ids = <TestUser, String>{};
    final emails = <TestUser, String>{};
    try {
      for (final user in TestUser.values) {
        final email = "lph-$run-${user.name}@example.com";
        final created = await service.auth.admin.createUser(
          AdminUserAttributes(
            email: email,
            password: _password,
            emailConfirm: true,
            userMetadata: {'full_name': user.name},
          ),
        );
        ids[user] = created.user!.id;
        emails[user] = email;
      }
      // Signup always makes a customer, so the Admin is promoted with the service key.
      await service
          .from('profiles')
          .update({'role': 'admin'})
          .eq('id', ids[TestUser.admin]!)
          .select()
          .single();
    } catch (_) {
      for (final id in ids.values) {
        try {
          await service.auth.admin.deleteUser(id);
        } catch (e) {
          stderr.writeln('create() cleanup could not delete user $id: $e');
        }
      }
      rethrow;
    }
    return TestBackend._(url, anonKey, service, ids, emails, run);
  }

  String idOf(TestUser who) => _ids[who]!;

  /// A client signed in as [who]. Cached per user to stay under the auth sign-in rate limit.
  Future<SupabaseClient> signedInAs(TestUser who) async {
    final cached = _clients[who];
    if (cached != null) return cached;
    final client = anon;
    await client.auth.signInWithPassword(
      email: _emails[who]!,
      password: _password,
    );
    return _clients[who] = client;
  }

  /// A client with no session: the anon role.
  SupabaseClient get anon => SupabaseClient(
    _url,
    _anonKey,
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );

  /// Copies a row so a test can change it and then put it back with [restoreRow].
  Future<Map<String, dynamic>> snapshotRow(String table, String id) async =>
      await service.from(table).select().eq('id', id).single();

  /// Puts a snapshot back, so the next test sees the seed rows again.
  Future<void> restoreRow(String table, Map<String, dynamic> original) async {
    await service.from(table).upsert(original);
  }

  /// Creates a user the cleanup will delete, e.g. to test signup metadata.
  Future<String> createExtraUser(Map<String, dynamic> metadata) async {
    final created = await service.auth.admin.createUser(
      AdminUserAttributes(
        email: "lph-$_run-extra${_extraUsers.length}@example.com",
        password: _password,
        emailConfirm: true,
        userMetadata: metadata,
      ),
    );
    _extraUsers.add(created.user!.id);
    return created.user!.id;
  }

  /// Inserts with the service client and remembers the row for [cleanup].
  /// Insert parents before children: cleanup deletes in reverse order.
  Future<Map<String, dynamic>> insertRow(
    String table,
    Map<String, dynamic> row,
  ) async {
    final res = await service.from(table).insert(row).select().single();
    _rows.add((table, res['id'].toString()));
    return res;
  }

  /// A random v4 uuid, for tables whose id comes from the caller (orders).
  String newId() => const Uuid().v4();

  /// Remembers a Storage object so [cleanup] removes it.
  void trackObject(String bucket, String path) => _objects.add((bucket, path));

  /// Uploads with [client] and tracks the object for cleanup.
  Future<void> upload(SupabaseClient client, String bucket, String path) async {
    trackObject(bucket, path);
    await client.storage
        .from(bucket)
        .uploadBinary(path, Uint8List.fromList([1, 2, 3]));
  }

  /// Best-effort cleanup. Order matters: Storage objects, then the fixture users' reviews
  /// and orders (orders cascade to order_items), which would otherwise block deleting the
  /// tracked catalog rows they reference; then tracked rows in reverse insertion order;
  /// then the auth users (addresses and cards go with the profile). Failures are printed
  /// to stderr and do not stop the rest.
  Future<void> cleanup() async {
    Future<void> quiet(String what, Future<dynamic> f) async {
      try {
        await f;
      } catch (e) {
        stderr.writeln('cleanup: $what failed: $e');
      }
    }

    final users = [..._ids.values, ..._extraUsers];
    for (final (bucket, path) in _objects) {
      await quiet(
        'remove $bucket/$path',
        service.storage.from(bucket).remove([path]),
      );
    }
    for (final id in users) {
      await quiet(
        'reviews of $id',
        service.from('reviews').delete().eq('customer_id', id),
      );
    }
    for (final id in users) {
      await quiet(
        'orders of $id',
        service.from('orders').delete().eq('customer_id', id),
      );
    }
    for (final (table, id) in _rows.reversed) {
      await quiet(
        'delete $table/$id',
        service.from(table).delete().eq('id', id),
      );
    }
    for (final id in users) {
      await quiet('delete user $id', service.auth.admin.deleteUser(id));
    }
  }
}
