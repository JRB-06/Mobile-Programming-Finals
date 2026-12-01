import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../core/order_status.dart';
import '../../models/account.dart';
import '../../models/admin.dart';
import '../../models/order.dart';
import '../../models/page.dart';
import '../repositories.dart';
import 'supabase_call.dart';

/// Maps INVALID_TRANSITION, BANNED, INVALID_RATING, INVALID_COMMENT and ALREADY_REVIEWED from cancel_order,
/// set_order_status and review_order_item; null for anything else.
/// The other codes are 42501, which guardCall already maps to PermissionException.
AppException? orderLifecycleError(PostgrestException e) {
  final m = e.message;
  final i = m.indexOf(':');
  return switch (i < 0 ? m : m.substring(0, i)) {
    'INVALID_TRANSITION' => const InvalidTransitionException(),
    'BANNED' => const BannedException(),
    'INVALID_RATING' => const ValidationException(
      'rating',
      'Pick a rating from 1 to 5.',
    ),
    'INVALID_COMMENT' => const ValidationException(
      'comment',
      'Keep your comment to 1000 characters.',
    ),
    'ALREADY_REVIEWED' => const AlreadyReviewedException(),
    _ => null,
  };
}

/// RLS scopes the reads (a Customer sees their own Orders, the Admin all); the RPCs own every write.
class SupabaseOrderRepository implements OrderRepository {
  SupabaseOrderRepository(this._client);

  final SupabaseClient _client;

  String get _uid {
    final u = _client.auth.currentUser;
    if (u == null) throw const PermissionException();
    return u.id;
  }

  @override
  Future<Page<Order>> list({OrderStatus? status, int page = 0}) async {
    _uid;
    page = page < 0 ? 0 : page;
    return guardCall(() async {
      var q = _client.from('orders').select();
      if (status != null) q = q.eq('status', status.name);
      // One extra row only says there is a next page.
      final rows = await q
          .order('created_at', ascending: false)
          .order('id', ascending: false)
          .range(page * pageSize, page * pageSize + pageSize)
          .retry(enabled: false, requestTimeout: readTimeout);
      return Page(
        items: [for (final r in rows.take(pageSize)) Order.fromJson(r)],
        page: page,
        hasMore: rows.length > pageSize,
      );
    });
  }

  Future<JsonRow> _row(String orderId) async {
    if (!isUuid(orderId)) throw const PermissionException();
    final row = await _client
        .from('orders')
        .select('*, order_items(*)')
        .eq('id', orderId)
        .maybeSingle()
        .timeout(readTimeout);
    if (row == null) throw const PermissionException();
    return row;
  }

  @override
  Future<OrderDetail> get(String orderId) async {
    final uid = _uid;
    return guardCall(() async {
      final row = await _row(orderId);
      final order = Order.fromJson(row);
      final items = [
        for (final i in row['order_items'] as List)
          OrderItem.fromJson(i as JsonRow),
      ];
      final isOwner = order.customerId == uid;
      var reviewable = <String>[];
      if (isOwner && order.status == OrderStatus.delivered) {
        final reviewed = await _client
            .from('reviews')
            .select('order_item_id')
            .inFilter('order_item_id', [for (final i in items) i.id])
            .timeout(readTimeout);
        final done = {for (final r in reviewed) r['order_item_id']};
        reviewable = [
          for (final i in items)
            if (!done.contains(i.id)) i.id,
        ];
      }
      CustomerRow? customer;
      if (!isOwner) {
        final c = await _client
            .rpc('customer_row', params: {'customer_id': order.customerId})
            .retry(enabled: false)
            .timeout(readTimeout);
        if (c != null) customer = CustomerRow.fromJson(c as JsonRow);
      }
      final address = row['shipping_address'];
      return OrderDetail(
        order: order,
        items: items,
        shippingAddress: address == null
            ? null
            : Address.fromJson(address as JsonRow),
        timeline: order.status.timeline,
        reviewableItemIds: reviewable,
        customer: customer,
      );
    });
  }

  /// Runs a write RPC (never retried) and returns the re-read Order.
  Future<Order> _write(
    String fn,
    Map<String, dynamic> params,
    String id,
  ) async {
    _uid;
    if (!isUuid(id)) throw const PermissionException();
    return guardCall(() async {
      try {
        await _client
            .rpc(fn, params: params)
            .retry(enabled: false)
            .timeout(readTimeout);
      } on PostgrestException catch (e) {
        throw orderLifecycleError(e) ?? e;
      }
      return Order.fromJson(await _row(id));
    });
  }

  @override
  Future<Order> cancel(String orderId) =>
      _write('cancel_order', {'order_id': orderId}, orderId);

  // shortcut: a retry after a lost response re-reads the status and can move one step further; add an expected-status argument (cross-team signature change) if that matters.
  @override
  Future<Order> advance(String orderId) async {
    if (!isUuid(orderId)) throw const PermissionException();
    final next = await guardCall(
      () async => Order.fromJson(await _row(orderId)).status.next,
    );
    // A null next goes to the server, which answers NOT_ADMIN or INVALID_TRANSITION.
    return _write('set_order_status', {
      'order_id': orderId,
      'status': next?.name,
    }, orderId);
  }

  @override
  Future<void> review(
    String orderItemId, {
    required int rating,
    String? comment,
  }) async {
    _uid;
    if (!isUuid(orderItemId)) throw const PermissionException();
    // The RPC validates in the Fake's order; trimming here matches the Fake's trim (btrim keeps newlines).
    return guardCall(() async {
      try {
        await _client
            .rpc(
              'review_order_item',
              params: {
                'order_item_id': orderItemId,
                'rating': rating,
                'comment': comment?.trim(),
              },
            )
            .retry(enabled: false)
            .timeout(readTimeout);
      } on PostgrestException catch (e) {
        throw orderLifecycleError(e) ?? e;
      }
    });
  }
}
