import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' show ClientException;
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../models/category.dart';
import '../../models/page.dart';
import '../../models/pharmacist.dart';
import '../../models/product.dart';
import '../../models/review.dart';
import '../local/local_db.dart';
import '../repositories.dart';

typedef _Row = Map<String, dynamic>;

/// A half-open connection must still reach the cache.
const _readTimeout = Duration(seconds: 10);

final _uuid = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  caseSensitive: false,
);

/// Cache key for one page of pharmacists or products (`filter` is null for pharmacists).
@visibleForTesting
String catalogCacheKey(
  String method,
  String query,
  ProductFilter? filter,
  int page,
) =>
    '$method:${jsonEncode([query.trim(), filter?.toJson(), page < 0 ? 0 : page])}';

/// Escapes \, % and _ so a user's text matches literally inside LIKE.
/// PostgREST also turns * into %, so a typed * becomes _ (any one character).
String _like(String q) => q
    .replaceAllMapped(RegExp(r'[\\%_]'), (m) => '\\${m[0]}')
    .replaceAll('*', '_');

/// The PostgREST `or` filter for the pharmacist search box.
@visibleForTesting
String pharmacistOrFilter(String query) {
  // Inside double quotes PostgREST only treats \ and " specially.
  final v = _like(query.trim())
      .replaceAllMapped(RegExp(r'[\\"]'), (m) => '\\${m[0]}');
  return 'name.ilike."%$v%",specialty.ilike."%$v%"';
}

class SupabaseCatalogRepository implements CatalogRepository {
  SupabaseCatalogRepository(this._client, this._local);

  final SupabaseClient _client;
  final LocalDb _local;

  @override
  Future<Page<Pharmacist>> pharmacists({String query = '', int page = 0}) {
    page = page < 0 ? 0 : page;
    final key = catalogCacheKey('pharmacists', query, null, page);
    return _cached(
      table: 'cached_pharmacists',
      key: key,
      page: page,
      fromJson: Pharmacist.fromJson,
      toJson: (p) => p.toJson(),
      fetch: () async {
        var q = _client.from('pharmacists').select().eq('archived', false);
        if (query.trim().isNotEmpty) q = q.or(pharmacistOrFilter(query));
        return q
            .order('name')
            .order('id')
            .range(page * pageSize, page * pageSize + pageSize)
            .retry(enabled: false, requestTimeout: _readTimeout);
      },
    );
  }

  @override
  Future<Page<ProductCard>> searchProducts({
    String query = '',
    ProductFilter filter = const ProductFilter(),
    int page = 0,
  }) {
    page = page < 0 ? 0 : page;
    final key = catalogCacheKey('products', query, filter, page);
    return _cached(
      table: 'cached_product_cards',
      key: key,
      page: page,
      fromJson: _card,
      toJson: (c) => c.toJson(),
      fetch: () async {
        var q = _client.from('product_cards').select();
        if (query.trim().isNotEmpty) {
          q = q.ilike('name', '%${_like(query.trim())}%');
        }
        if (filter.pharmacistId != null) {
          q = q.eq('pharmacist_id', filter.pharmacistId!);
        }
        if (filter.categoryId != null) {
          q = q.eq('category_id', filter.categoryId!);
        }
        if (filter.tier != null) {
          q = q.contains('tiers', [filter.toJson()['tier']]);
        }
        final sorted = switch (filter.sort) {
          ProductSort.newest => q,
          ProductSort.priceAsc => q.order('min_price', ascending: true),
          ProductSort.priceDesc => q.order('min_price', ascending: false),
          ProductSort.rating =>
            q
                .order('rating', ascending: false)
                .order('review_count', ascending: false),
        };
        return sorted
            .order('created_at', ascending: false)
            .order('id', ascending: false)
            .range(page * pageSize, page * pageSize + pageSize)
            .retry(enabled: false, requestTimeout: _readTimeout);
      },
    );
  }

  // Reads skip postgrest's backoff retry (7s) so an offline call reaches the cache at once.
  @override
  Future<ProductDetail> getProduct(String productId) => _guard(() async {
    _requireUuid(productId);
    final card = await _visibleCard(productId);
    final extra = await _client
        .from('products')
        .select(
          'description, product_images(path, sort_order), product_variants(*)',
        )
        .eq('id', productId)
        .eq('product_variants.archived', false)
        .order('purity', referencedTable: 'product_variants', ascending: false)
        .order('sort_order', referencedTable: 'product_images')
        .order('id', referencedTable: 'product_images')
        .single()
        .retry(enabled: false, requestTimeout: _readTimeout);
    return ProductDetail.fromJson({
      ..._cardJson(card),
      'description': extra['description'],
      'images': [
        for (final i in extra['product_images'] as List)
          _url(i['path'] as String)!,
      ],
      'variants': extra['product_variants'],
    });
  });

  @override
  Future<Page<Review>> productReviews(String productId, {int page = 0}) {
    page = page < 0 ? 0 : page;
    return _guard(() async {
      _requireUuid(productId);
      await _visibleCard(productId);
      final rows = await _client
          .from('reviews')
          .select('id, product_id, rating, comment, created_at')
          .eq('product_id', productId)
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(page * pageSize, page * pageSize + pageSize)
          .retry(enabled: false, requestTimeout: _readTimeout);
      return _toPage(rows, page, Review.fromJson);
    });
  }

  @override
  Future<List<Category>> categories() => _guard(
    () async {
      final rows = await _client
          .from('categories')
          .select()
          .order('name')
          .retry(enabled: false, requestTimeout: _readTimeout);
      final list = rows.map(Category.fromJson).toList();
      try {
        await _local.db.transaction((txn) async {
          await txn.delete('cached_categories');
          for (final c in list) {
            await txn.insert('cached_categories', {
              'id': c.id,
              'json': jsonEncode(c.toJson()),
            });
          }
        });
      } catch (_) {
        // The fetched data is good even if it could not be cached.
      }
      return list;
    },
    fallback: () async {
      final rows = await _local.db.query('cached_categories', orderBy: 'rowid');
      if (rows.isEmpty) return null;
      return [
        for (final r in rows)
          Category.fromJson(jsonDecode(r['json']! as String) as _Row),
      ];
    },
  );

  Future<_Row> _visibleCard(String id) async {
    final card = await _client
        .from('product_cards')
        .select()
        .eq('id', id)
        .maybeSingle()
        .retry(enabled: false, requestTimeout: _readTimeout);
    if (card == null) throw UnavailableException(id);
    return card;
  }

  Future<Page<T>> _cached<T>({
    required String table,
    required String key,
    required int page,
    required T Function(_Row) fromJson,
    required _Row Function(T) toJson,
    required Future<List<_Row>> Function() fetch,
  }) => _guard(
    () async {
      final result = _toPage(await fetch(), page, fromJson);
      // shortcut: one row per distinct query and page, kept until sign-out. Prune by cached_at if it grows.
      try {
        await _local.db.insert(table, {
          'key': key,
          'json': jsonEncode({
            'items': result.items.map(toJson).toList(),
            'has_more': result.hasMore,
          }),
          'cached_at': DateTime.now().millisecondsSinceEpoch,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      } catch (_) {
        // The fetched data is good even if it could not be cached.
      }
      return result;
    },
    fallback: () async {
      final rows = await _local.db.query(
        table,
        where: 'key = ?',
        whereArgs: [key],
      );
      if (rows.isEmpty) return null;
      final c = jsonDecode(rows.first['json']! as String) as _Row;
      return Page(
        items: [for (final i in c['items'] as List) fromJson(i as _Row)],
        page: page,
        hasMore: c['has_more'] as bool,
      );
    },
  );

  /// `rows` holds up to pageSize + 1 rows; the extra one only says there is a next page.
  Page<T> _toPage<T>(List<_Row> rows, int page, T Function(_Row) fromJson) =>
      Page(
        items: rows.take(pageSize).map(fromJson).toList(),
        page: page,
        hasMore: rows.length > pageSize,
      );

  ProductCard _card(_Row row) => ProductCard.fromJson(_cardJson(row));

  _Row _cardJson(_Row row) => {
    ...row,
    'image_url': _url(row['image_url'] as String?),
  };

  /// image_url holds a Storage path in the product-images bucket; seed rows hold full URLs.
  String? _url(String? path) => path == null || path.startsWith('http')
      ? path
      : _client.storage.from('product-images').getPublicUrl(path);

  /// Runs [body]. On a network failure returns [fallback]'s cached value, else OfflineException.
  Future<T> _guard<T>(
    Future<T> Function() body, {
    Future<T?> Function()? fallback,
  }) async {
    try {
      return await body();
    } catch (e) {
      if (e is AppException) rethrow;
      if (_isNetwork(e)) {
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

  bool _isNetwork(Object e) =>
      e is SocketException ||
      e is HandshakeException ||
      e is TimeoutException ||
      e is ClientException ||
      // An expired token is refreshed before each request; offline that fails first.
      e is AuthRetryableFetchException;

  void _requireUuid(String id) {
    if (!_uuid.hasMatch(id)) throw UnavailableException(id);
  }
}
