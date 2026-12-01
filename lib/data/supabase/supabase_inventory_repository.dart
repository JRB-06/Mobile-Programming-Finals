import 'dart:typed_data';

import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_exception.dart';
import '../../models/category.dart';
import '../../models/inventory.dart';
import '../../models/page.dart';
import '../../models/pharmacist.dart';
import '../../models/product.dart';
import '../fake/fake_inventory_repository.dart'
    show lowStockLimit, maxProductImages;
import '../repositories.dart';
import 'image_resize.dart';
import 'supabase_call.dart';
import 'supabase_catalog_repository.dart' show likeEscape, pharmacistOrFilter;

/// An upload or image-row write failed after the Product rows were saved.
class _ImageStepFailed implements Exception {
  const _ImageStepFailed();
}

typedef ImageUpload = Future<void> Function(String path, Uint8List jpeg);

/// Pharmacists, Categories and Products with their images.
class SupabaseInventoryRepository implements InventoryRepository {
  /// [upload] is a test seam; it defaults to the product-images bucket.
  SupabaseInventoryRepository(this._client, {ImageUpload? upload})
    : _upload =
          upload ??
          ((path, jpeg) => _client.storage
              .from(_bucket)
              .uploadBinary(
                path,
                jpeg,
                fileOptions: const FileOptions(
                  contentType: 'image/jpeg',
                  upsert: false,
                ),
              ));

  static const _bucket = 'product-images';
  static const _uploadTimeout = Duration(seconds: 30);

  final SupabaseClient _client;
  final ImageUpload _upload;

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

  static const _productSelect =
      '*, product_variants(*), product_images(path, sort_order)';

  ManagedProduct _managed(Map<String, dynamic> row) {
    final images = [...(row['product_images'] as List).cast<Map>()]
      ..sort(
        (a, b) => (a['sort_order'] as int).compareTo(b['sort_order'] as int),
      );
    return ManagedProduct.fromJson({
      ...row,
      'variants': row['product_variants'],
      'images': [for (final i in images) i['path']],
    });
  }

  @override
  Future<Page<ManagedProduct>> products({
    String query = '',
    bool includeArchived = false,
    int page = 0,
  }) {
    page = page < 0 ? 0 : page;
    return guardCall(() async {
      await _requireAdmin();
      var q = _client.from('products').select(_productSelect);
      if (!includeArchived) q = q.eq('archived', false);
      final term = query.trim();
      if (term.isNotEmpty) {
        q = q.ilike('name', '%${likeEscape(term)}%');
      }
      final rows = await q
          .order('created_at', ascending: false)
          .order('id')
          .order('id', referencedTable: 'product_variants')
          .range(page * pageSize, page * pageSize + pageSize)
          .retry(enabled: false, requestTimeout: readTimeout);
      return Page(
        items: rows.take(pageSize).map(_managed).toList(),
        page: page,
        hasMore: rows.length > pageSize,
      );
    });
  }

  Future<ManagedProduct> _get(String productId) async {
    _requireUuid(productId);
    final row = await _client
        .from('products')
        .select(_productSelect)
        .eq('id', productId)
        .order('id', referencedTable: 'product_variants')
        .maybeSingle()
        .retry(enabled: false, requestTimeout: readTimeout);
    if (row == null) throw UnavailableException(productId);
    return _managed(row);
  }

  @override
  Future<ManagedProduct> getProduct(String productId) => guardCall(() async {
    await _requireAdmin();
    return _get(productId);
  });

  @override
  Future<ManagedProduct> saveProduct(ProductInput input) => guardCall(() async {
    await _requireAdmin();
    for (final id in [
      input.id,
      input.pharmacistId,
      input.categoryId,
      for (final v in input.variants) v.id,
    ]) {
      if (id != null) _requireUuid(id);
    }
    final productId = input.id;
    final current = productId == null
        ? const <String>[]
        : await _imagePaths(productId);
    // Only this product's own paths: a removed path of another product is ignored.
    final removed = current.where(input.removedImages.contains).toList();
    final kept = current.where((p) => !removed.contains(p)).toList();
    final ordered = [
      ...input.imageOrder.where(kept.contains),
      ...kept.where((p) => !input.imageOrder.contains(p)),
    ];
    if (kept.length + input.newImages.length > maxProductImages) {
      throw const ValidationException('images', 'At most 5 images per product');
    }
    final jpegs = <Uint8List>[];
    for (final f in input.newImages) {
      final jpeg = await resizeFile(f);
      if (jpeg == null) {
        throw const ValidationException('images', 'Choose a valid image file');
      }
      jpegs.add(jpeg);
    }
    final String id;
    try {
      id =
          await _client
                  .rpc(
                    'save_product',
                    params: {
                      'p': {
                        'id': input.id,
                        'pharmacist_id': input.pharmacistId,
                        'category_id': input.categoryId,
                        'name': input.name,
                        'description': input.description,
                        'variants': [
                          for (final v in input.variants) v.toJson(),
                        ],
                      },
                    },
                  )
                  .retry(enabled: false)
                  .timeout(readTimeout)
              as String;
    } on PostgrestException catch (e) {
      throw switch (e.message.split(':').first) {
        'INVALID_PURITY' => const ValidationException(
          'purity',
          'Purity must be between 0 and 100',
        ),
        'INVALID_PRICE' => const ValidationException(
          'price',
          'Price must be more than zero',
        ),
        'INVALID_STOCK' => const ValidationException(
          'stock',
          'Stock cannot be negative',
        ),
        'INVALID_NAME' => const ValidationException(
          'name',
          'Name cannot be empty',
        ),
        'INVALID_SIZE_LABEL' => const ValidationException(
          'sizeLabel',
          'Size label cannot be empty',
        ),
        'STOCK_CHANGED' => const ValidationException(
          'stock',
          'Stock changed since you opened this product. Reload and try again.',
        ),
        'UNAVAILABLE' => UnavailableException(e.message.split(':').last),
        _ => e,
      };
    }
    final saved = [...ordered];
    try {
      await _syncImages(id, input, removed, ordered, jpegs, saved);
    } on _ImageStepFailed {
      ManagedProduct product;
      try {
        product = await _get(id);
      } catch (_) {
        // Rows are committed but unreadable now; variants are unknown here.
        product = ManagedProduct(
          id: id,
          pharmacistId: input.pharmacistId,
          categoryId: input.categoryId,
          name: input.name,
          description: input.description,
          images: saved,
        );
      }
      throw PartialSaveException(product);
    }
    return _get(id);
  });

  Future<List<String>> _imagePaths(String productId) async {
    _requireUuid(productId);
    final rows = await _client
        .from('product_images')
        .select('path')
        .eq('product_id', productId)
        .retry(enabled: false, requestTimeout: readTimeout);
    return [for (final r in rows) r['path'] as String];
  }

  /// Applies removals and the final order, then uploads new files after the kept ones.
  Future<void> _syncImages(
    String id,
    ProductInput input,
    List<String> removed,
    List<String> ordered,
    List<Uint8List> jpegs,
    List<String> saved,
  ) async {
    if (removed.isNotEmpty) {
      await _imageStep(
        () => _client
            .from('product_images')
            .delete()
            .eq('product_id', id)
            .inFilter('path', removed)
            .retry(enabled: false, requestTimeout: readTimeout),
      );
      await _removeObjects([
        for (final p in removed)
          if (!p.startsWith('http')) p,
      ]);
    }
    await _imageStep(
      () => Future.wait([
        for (final (i, p) in ordered.indexed)
          _client
              .from('product_images')
              .update({'sort_order': i})
              .eq('product_id', id)
              .eq('path', p)
              .retry(enabled: false, requestTimeout: readTimeout),
      ]),
    );
    for (final (i, jpeg) in jpegs.indexed) {
      final name = input.newImages[i].path
          .split(RegExp(r'[\\/]'))
          .last
          .replaceFirst(RegExp(r'\.[^.]*$'), '')
          .replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
      final path = '$id/${const Uuid().v4()}-$name.jpg';
      // The seam may throw anything, so every failure of the upload call counts.
      try {
        await _upload(path, jpeg).timeout(_uploadTimeout);
      } catch (_) {
        throw const _ImageStepFailed();
      }
      try {
        await _imageStep(
          () => _client
              .from('product_images')
              .insert({
                'product_id': id,
                'path': path,
                'sort_order': ordered.length + i,
              })
              .retry(enabled: false, requestTimeout: readTimeout),
        );
      } catch (_) {
        await _removeObjects([path]);
        rethrow;
      }
      saved.add(path);
    }
  }

  /// Runs one image-row write; a network or Postgrest failure becomes [_ImageStepFailed].
  /// Programming errors (not Exceptions) pass through.
  Future<void> _imageStep(Future<Object?> Function() write) async {
    try {
      await write();
    } on Exception {
      throw const _ImageStepFailed();
    }
  }

  /// Best effort: an orphaned object is harmless, a failed save is not.
  Future<void> _removeObjects(List<String> paths) async {
    if (paths.isEmpty) return;
    try {
      await _client.storage.from(_bucket).remove(paths).timeout(readTimeout);
    } catch (_) {}
  }

  @override
  Future<void> setArchived(String productId, bool archived) =>
      guardCall(() async {
        await _requireAdmin();
        _requireUuid(productId);
        final rows = await _client
            .from('products')
            .update({'archived': archived})
            .eq('id', productId)
            .select('id');
        if (rows.isEmpty) throw UnavailableException(productId);
      });

  @override
  Future<void> deleteProduct(String productId) => guardCall(() async {
    await _requireAdmin();
    _requireUuid(productId);
    try {
      final rows = await _client
          .from('products')
          .delete()
          .eq('id', productId)
          .select('id');
      if (rows.isEmpty) throw UnavailableException(productId);
    } on PostgrestException catch (e) {
      if (e.code == '23503') throw const HasOrdersException();
      rethrow;
    }
    try {
      final files = await _client.storage.from(_bucket).list(path: productId);
      await _removeObjects([for (final f in files) '$productId/${f.name}']);
    } catch (_) {}
  });

  @override
  Future<List<LowStockVariant>> lowStock() => guardCall(() async {
    await _requireAdmin();
    final rows = await _client
        .from('product_variants')
        .select('*, products(name)')
        .eq('archived', false)
        .lte('stock', lowStockLimit)
        .order('stock')
        .order('id')
        .retry(enabled: false, requestTimeout: readTimeout);
    return [
      for (final r in rows)
        LowStockVariant(
          variantId: r['id'] as String,
          productId: r['product_id'] as String,
          productName: (r['products'] as Map)['name'] as String,
          variantLabel: Variant.fromJson(r).label,
          stock: r['stock'] as int,
        ),
    ];
  });
}
