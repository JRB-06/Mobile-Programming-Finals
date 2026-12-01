import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../core/money.dart';
import '../../core/order_math.dart';
import '../../core/tier.dart';
import '../../models/cart.dart';
import '../../models/product.dart';
import '../local/local_db.dart';
import '../repositories.dart';
import 'supabase_call.dart';

typedef _Row = JsonRow;

const _select =
    'id, product_id, purity, size_label, price, stock, archived, '
    'products(id, name, archived, pharmacists(name, archived), '
    'product_images(path, sort_order))';

/// The Cart lives in sqflite (qty + last live line data); stock, price and
/// availability are read live and fall back to that stored line data offline.
class SupabaseCartRepository implements CartRepository {
  SupabaseCartRepository(this._client, this._local);

  final SupabaseClient _client;
  final LocalDb _local;
  final _watchers = <Future<void> Function()>{};

  Future<void> _notify() =>
      Future.wait([for (final w in _watchers.toList()) w()]);

  @override
  Stream<Cart> watchCart() {
    late final StreamController<Cart> out;
    var busy = false;
    var stale = false;
    // One live read at a time; a change during a read triggers another after it.
    Future<void> refresh() async {
      if (busy) {
        stale = true;
        return;
      }
      busy = true;
      try {
        do {
          stale = false;
          out.add(await _read());
        } while (stale);
      } catch (e, st) {
        out.addError(e, st);
      } finally {
        busy = false;
      }
    }

    // A change shows from sqflite at once, even while a live read is in flight;
    // the returned future completes when that snapshot is out.
    Future<void> changed() {
      final shown = _read(localOnly: true).then((c) {
        if (!out.isClosed) out.add(c);
      }, onError: (_) {});
      unawaited(refresh());
      return shown;
    }

    out = StreamController<Cart>(
      onListen: () {
        _watchers.add(changed);
        refresh();
      },
      onCancel: () => _watchers.remove(changed),
    );
    return out.stream.distinct();
  }

  @override
  Future<void> add(String variantId, {int qty = 1}) async {
    if (qty < 1) {
      throw const ValidationException('qty', 'Quantity must be at least 1.');
    }
    await guardCall(() async {
      if (!isUuid(variantId)) throw UnavailableException(variantId);
      final d = (await _variants([variantId]))[variantId];
      if (d == null || d['unavailable'] == true) {
        throw UnavailableException(variantId);
      }
      final stock = d['stock'] as int;
      if (stock <= 0) throw OutOfStockException(variantId);
      final json = jsonEncode(d);
      // One transaction: concurrent adds must neither collide nor lose an increment.
      await _local.db.transaction((txn) async {
        await txn.insert('cart_items', {
          'variant_id': variantId,
          'qty': 0,
          'added_at': DateTime.now().millisecondsSinceEpoch,
          'line_json': json,
        }, conflictAlgorithm: ConflictAlgorithm.ignore);
        await txn.rawUpdate(
          'UPDATE cart_items SET qty = min(qty + ?, ?), line_json = ? '
          'WHERE variant_id = ?',
          [qty, stock, json, variantId],
        );
      });
      await _notify();
    });
  }

  @override
  Future<void> setQty(String variantId, int qty) async {
    if (qty < 0) {
      throw const ValidationException('qty', 'Quantity cannot be negative.');
    }
    if (qty == 0) return remove(variantId);
    await guardCall(() async {
      final rows = await _local.db.query(
        'cart_items',
        where: 'variant_id = ?',
        whereArgs: [variantId],
      );
      if (rows.isEmpty) return;
      _Row? d;
      try {
        d = (await _variants([variantId]))[variantId];
      } catch (e) {
        if (!isNetworkError(e)) rethrow;
        d = _usable(rows.first);
      }
      final stock = d?['stock'] as int?;
      await _local.db.update(
        'cart_items',
        {'qty': stock != null && stock > 0 ? min(qty, stock) : qty},
        where: 'variant_id = ?',
        whereArgs: [variantId],
      );
      await _notify();
    });
  }

  @override
  Future<void> remove(String variantId) async {
    await guardCall(
      () => _local.db.delete(
        'cart_items',
        where: 'variant_id = ?',
        whereArgs: [variantId],
      ),
    );
    await _notify();
  }

  /// Drops the Cart lines of the ordered Variants, whole, as the Fake does;
  /// lines of other Variants stay.
  Future<void> removeOrdered(Iterable<String> variantIds) async {
    await _local.db.transaction((txn) async {
      for (final id in variantIds) {
        await txn.delete('cart_items', where: 'variant_id = ?', whereArgs: [id]);
      }
    });
    await _notify();
  }

  /// [localOnly] skips the network: a change shows at once, the live read follows.
  Future<Cart> _read({bool localOnly = false}) async {
    final rows = await _local.db.query(
      'cart_items',
      orderBy: 'added_at, rowid',
    );
    if (rows.isEmpty) return _cart(const [], Money.zero);
    if (localOnly) return _offline(rows);
    final ids = [for (final r in rows) r['variant_id']! as String];
    return guardCall(() async {
      final res = await Future.wait<Object>([_variants(ids), _fee()]);
      final live = res[0] as Map<String, _Row>;
      final fee = res[1] as Money;
      final lines = <CartLine>[];
      final fresh = <String, _Row>{};
      for (final r in rows) {
        final id = r['variant_id']! as String;
        // RLS hides what a Customer may no longer see.
        final d = live[id] ?? _usable(r, hidden: true);
        if (d == null) continue;
        fresh[id] = d;
        lines.add(_line(id, r['qty']! as int, d));
      }
      try {
        await _local.db.transaction((txn) async {
          for (final e in fresh.entries) {
            await txn.update(
              'cart_items',
              {'line_json': jsonEncode(e.value)},
              where: 'variant_id = ?',
              whereArgs: [e.key],
            );
          }
          await txn.insert('cached_settings', {
            'id': 1,
            'shipping_fee': fee.centavos,
          }, conflictAlgorithm: ConflictAlgorithm.replace);
        });
      } catch (_) {
        // The live Cart is good even if it could not be cached.
      }
      return _cart(lines, fee);
    }, fallback: () => _offline(rows));
  }

  Future<Cart> _offline(List<_Row> rows) async {
    final lines = <CartLine>[];
    for (final r in rows) {
      final d = _usable(r);
      if (d != null) {
        lines.add(_line(r['variant_id']! as String, r['qty']! as int, d));
      }
    }
    var fee = Money.zero;
    try {
      final f = await _local.db.query('cached_settings');
      if (f.isNotEmpty) fee = Money(f.first['shipping_fee']! as int);
    } catch (_) {
      // No cached fee: the Cart still shows.
    }
    return _cart(lines, fee);
  }

  Cart _cart(List<CartLine> lines, Money fee) => Cart(
    lines: lines,
    quote: quoteOrder(
      lines: [
        for (final l in lines)
          if (l.availability is LineOk)
            QuoteLine(unitPrice: l.unitPrice, qty: l.qty),
      ],
      shippingFee: fee,
    ),
  );

  CartLine _line(String id, int qty, _Row d) {
    final stock = d['stock'] as int;
    return CartLine(
      variantId: id,
      productId: d['product_id'] as String,
      productName: d['product_name'] as String,
      pharmacistName: d['pharmacist_name'] as String,
      variantLabel: d['label'] as String,
      tier: Tier.values.byName(d['tier'] as String),
      imageUrl: d['image_url'] as String?,
      unitPrice: Money(d['price'] as int),
      qty: qty,
      availability: d['unavailable'] == true
          ? const LineAvailability.unavailable()
          : stock <= 0
          ? const LineAvailability.outOfStock()
          : qty > stock
          ? LineAvailability.reducedStock(stock)
          : const LineAvailability.ok(),
    );
  }

  /// Stored line data, or null when it is missing or cannot build a CartLine.
  _Row? _usable(_Row row, {bool hidden = false}) {
    try {
      final json = row['line_json'] as String?;
      if (json == null) return null;
      final d = {...jsonDecode(json) as _Row, if (hidden) 'unavailable': true};
      _line(row['variant_id']! as String, row['qty']! as int, d);
      return d;
    } catch (_) {
      return null;
    }
  }

  /// Live line data by variant id; a variant RLS hides is absent.
  Future<Map<String, _Row>> _variants(List<String> ids) async {
    final rows = await _client
        .from('product_variants')
        .select(_select)
        .inFilter('id', ids)
        .retry(enabled: false, requestTimeout: readTimeout);
    final out = <String, _Row>{};
    for (final v in rows) {
      final p = v['products'] as _Row?;
      final ph = p?['pharmacists'] as _Row?;
      if (p == null || ph == null) continue;
      final variant = Variant.fromJson(v);
      final images = [...p['product_images'] as List]
        ..sort(
          (a, b) => (a['sort_order'] as int).compareTo(b['sort_order'] as int),
        );
      out[variant.id] = {
        'product_id': p['id'],
        'product_name': p['name'],
        'pharmacist_name': ph['name'],
        'label': variant.label,
        'tier': variant.tier.name,
        'image_url': images.isEmpty
            ? null
            : publicImageUrl(_client, images.first['path'] as String),
        'price': variant.price.centavos,
        'stock': variant.stock,
        'unavailable':
            variant.archived || p['archived'] == true || ph['archived'] == true,
      };
    }
    return out;
  }

  Future<Money> _fee() async {
    final row = await _client
        .from('settings')
        .select('shipping_fee')
        .single()
        .retry(enabled: false, requestTimeout: readTimeout);
    return Money.parse(row['shipping_fee']!);
  }
}
