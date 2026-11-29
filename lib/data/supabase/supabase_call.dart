import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' show ClientException;
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../models/app_user.dart';

typedef JsonRow = Map<String, dynamic>;

AppUser appUserFromRow(Map<String, dynamic> row, User user) => AppUser(
  id: user.id,
  email: user.email ?? '',
  fullName: row['full_name'] as String? ?? '',
  phone: row['phone'] as String?,
  avatarUrl: row['avatar_url'] as String?,
  role: UserRole.fromDb(row['role'] as String),
  isBanned: row['is_banned'] as bool? ?? false,
);

/// A half-open connection must still reach the cache.
const readTimeout = Duration(seconds: 10);

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

bool isUuid(String id) => _uuid.hasMatch(id);

/// [path] is a Storage path in the product-images bucket; seed rows hold full URLs.
String publicImageUrl(SupabaseClient client, String path) =>
    path.startsWith('http')
    ? path
    : client.storage.from('product-images').getPublicUrl(path);

bool isNetworkError(Object e) =>
    e is SocketException ||
    e is HandshakeException ||
    e is TimeoutException ||
    e is ClientException ||
    // An expired token is refreshed before each request; offline that fails first.
    e is AuthRetryableFetchException;

/// Runs [body]. On a network failure returns [fallback]'s cached value, else OfflineException.
/// A [fallback] that throws counts as a miss.
Future<T> guardCall<T>(
  Future<T> Function() body, {
  Future<T?> Function()? fallback,
}) async {
  try {
    return await body();
  } catch (e) {
    if (e is AppException) rethrow;
    if (isNetworkError(e)) {
      T? cached;
      try {
        cached = await fallback?.call();
      } catch (_) {
        // A stale or corrupt cache row counts as a miss.
      }
      if (cached != null) return cached;
      throw const OfflineException();
    }
    if (e is PostgrestException &&
        (e.code == '42501' || e.code == '401' || e.code == '403')) {
      throw const PermissionException();
    }
    throw UnknownException(e);
  }
}
