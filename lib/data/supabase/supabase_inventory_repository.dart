import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../models/category.dart';
import '../../models/inventory.dart';
import '../../models/page.dart';
import '../../models/pharmacist.dart';
import '../repositories.dart';
import 'supabase_call.dart';
import 'supabase_catalog_repository.dart' show pharmacistOrFilter;

/// Pharmacists and Categories. Products are issue #17.
class SupabaseInventoryRepository implements InventoryRepository {
  SupabaseInventoryRepository(this._client);

  final SupabaseClient _client;

  /// RLS blocks Customer writes, but their UPDATE/DELETE just match 0 rows and their SELECT works.
  Future<void> _requireAdmin() async {
    if (_client.auth.currentUser == null) throw const PermissionException();
    if (await _client.rpc('is_admin').timeout(readTimeout) != true) {
      throw const PermissionException();
    }
  }

  void _requireUuid(String id) {
    if (!isUuid(id)) throw UnavailableException(id);
  }

  @override
  Future<Page<Pharmacist>> pharmacists({
    String query = '',
    bool includeArchived = false,
    int page = 0,
  }) {
    page = page < 0 ? 0 : page;
    return guardCall(() async {
      await _requireAdmin();
      var q = _client.from('pharmacists').select();
      if (!includeArchived) q = q.eq('archived', false);
      if (query.trim().isNotEmpty) q = q.or(pharmacistOrFilter(query));
      final rows = await q
          .order('name')
          .order('id')
          .range(page * pageSize, page * pageSize + pageSize)
          .retry(enabled: false, requestTimeout: readTimeout);
      return Page(
        items: rows.take(pageSize).map(Pharmacist.fromJson).toList(),
        page: page,
        hasMore: rows.length > pageSize,
      );
    });
  }

  @override
  Future<Pharmacist> savePharmacist(PharmacistInput p) => guardCall(() async {
    await _requireAdmin();
    final id = p.id;
    if (id == null) {
      return Pharmacist.fromJson(
        await _client.from('pharmacists').insert(p.toJson()).select().single(),
      );
    }
    _requireUuid(id);
    // archived is left out of the payload, so a save never changes it.
    final row = await _client
        .from('pharmacists')
        .update(p.toJson()..remove('id'))
        .eq('id', id)
        .select()
        .maybeSingle();
    if (row == null) throw UnavailableException(id);
    return Pharmacist.fromJson(row);
  });

  @override
  Future<void> setPharmacistArchived(String pharmacistId, bool archived) =>
      guardCall(() async {
        await _requireAdmin();
        _requireUuid(pharmacistId);
        final rows = await _client
            .from('pharmacists')
            .update({'archived': archived})
            .eq('id', pharmacistId)
            .select('id');
        if (rows.isEmpty) throw UnavailableException(pharmacistId);
      });

  @override
  Future<Category> saveCategory(CategoryInput c) => guardCall(() async {
    await _requireAdmin();
    final id = c.id;
    if (id != null) _requireUuid(id);
    try {
      if (id == null) {
        return Category.fromJson(
          await _client.from('categories').insert(c.toJson()).select().single(),
        );
      }
      final row = await _client
          .from('categories')
          .update(c.toJson()..remove('id'))
          .eq('id', id)
          .select()
          .maybeSingle();
      if (row == null) throw UnavailableException(id);
      return Category.fromJson(row);
    } on PostgrestException catch (e) {
      // On update PostgREST puts the Postgres code in the message and 409 in code.
      if (e.code == '23505' || e.message.contains('"23505"')) {
        throw const ValidationException(
          'name',
          'A category with this name already exists.',
        );
      }
      rethrow;
    }
  });

  @override
  Future<void> deleteCategory(String id) => guardCall(() async {
    await _requireAdmin();
    _requireUuid(id);
    try {
      await _client.from('categories').delete().eq('id', id);
    } on PostgrestException catch (e) {
      if (e.code == '23503') throw const InUseException();
      rethrow;
    }
  });

  // shortcut: product methods are unimplemented until issue #17.
  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError(
    'SupabaseInventoryRepository products: issue #17',
  );
}
