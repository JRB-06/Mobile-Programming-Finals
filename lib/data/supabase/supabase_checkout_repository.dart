import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../core/money.dart';
import '../../models/order.dart';
import '../local/local_db.dart';
import '../repositories.dart';
import 'supabase_call.dart';
import 'supabase_cart_repository.dart';

/// Maps a place_order failure to an AppException; null when it is not one of ours.
/// The code is the message up to the first ':' and must match exactly.
AppException? placeOrderError(PostgrestException e) {
  final m = e.message;
  final i = m.indexOf(':');
  final code = i < 0 ? m : m.substring(0, i);
  final arg = i < 0 ? '' : m.substring(i + 1);
  return switch (code) {
    'BANNED' => const BannedException(),
    'CARD_DECLINED' => const CardDeclinedException(),
    'EMPTY_CART' => const ValidationException('cart', 'Your cart is empty.'),
    'INVALID_ITEMS' => const ValidationException(
      'cart',
      'Your cart has an invalid item.',
    ),
    'ADDRESS_NOT_YOURS' => const ValidationException(
      'address',
      'Choose a delivery address.',
    ),
    'CARD_NOT_YOURS' => const ValidationException(
      'card',
      'Choose a payment card.',
    ),
    'OUT_OF_STOCK' when i >= 0 => OutOfStockException(arg),
    'UNAVAILABLE' when i >= 0 => UnavailableException(arg),
    _ => null,
  };
}

/// Sends the global Cart's variant ids and qty to place_order; the server prices it.
class SupabaseCheckoutRepository implements CheckoutRepository {
  SupabaseCheckoutRepository(this._client, this._local, this._cart);

  final SupabaseClient _client;
  final LocalDb _local;
  final SupabaseCartRepository _cart;

  @override
  Future<Order> placeOrder({
    required String orderId,
    required String addressId,
    required String cardId,
  }) async {
    if (_client.auth.currentUser == null) throw const PermissionException();
    final ordered = await guardCall(() async {
      final rows = await _local.db.query(
        'cart_items',
        columns: ['variant_id', 'qty'],
      );
      return {
        for (final r in rows) r['variant_id']! as String: r['qty']! as int,
      };
    });
    final (order, items) = await guardCall(() async {
      try {
        // Never retried: a replay is the caller's decision (same orderId is safe).
        await _client
            .rpc(
              'place_order',
              params: {
                'order_id': orderId,
                'items': [
                  for (final e in ordered.entries)
                    {'variant_id': e.key, 'qty': e.value},
                ],
                'address_id': addressId,
                'card_id': cardId,
              },
            )
            .retry(enabled: false)
            .timeout(readTimeout);
      } on PostgrestException catch (e) {
        throw placeOrderError(e) ?? e;
      }
      final row = await _client
          .from('orders')
          .select('*, order_items(variant_id)')
          .eq('id', orderId)
          .single()
          .timeout(readTimeout);
      // The Order's own lines, not the Cart's: a replay must not clear lines it never ordered.
      final lines = [
        for (final i in row['order_items'] as List) i['variant_id'] as String,
      ];
      return (Order.fromJson(row), lines);
    });
    try {
      await _cart.removeOrdered(items);
    } catch (e) {
      // The Order exists; a Cart that failed to clear must not hide that.
      debugPrint('placeOrder: Cart not cleared for $orderId: $e');
    }
    return order;
  }

  @override
  Future<Money> shippingFee() => guardCall(() async {
    final row = await _client
        .from('settings')
        .select('shipping_fee')
        .single()
        .timeout(readTimeout);
    return Money.parse(row['shipping_fee']!);
  });
}
