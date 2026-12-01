import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../core/money.dart';
import '../../models/admin.dart';
import '../../models/converters.dart';
import '../../models/page.dart';
import '../repositories.dart';
import 'supabase_call.dart';

/// Every method is one admin RPC; the RPC owns the Admin check (42501 becomes PermissionException).
class SupabaseAdminRepository implements AdminRepository {
  SupabaseAdminRepository(this._client);

  final SupabaseClient _client;

  /// Runs a write-or-read RPC (never retried) after the signed-in check.
  Future<Object?> _rpc(String fn, Map<String, dynamic> params) {
    if (_client.auth.currentUser == null) throw const PermissionException();
    return guardCall(() async {
      try {
        return await _client
            .rpc(fn, params: params)
            .retry(enabled: false)
            .timeout(readTimeout);
      } on PostgrestException catch (e) {
        final i = e.message.indexOf(':');
        throw switch (i < 0 ? e.message : e.message.substring(0, i)) {
          'UNAVAILABLE' when i >= 0 => UnavailableException(
            e.message.substring(i + 1),
          ),
          'INVALID_FEE' => const ValidationException(
            'fee',
            'Shipping fee must be between 0 and 100,000.00',
          ),
          _ => e,
        };
      }
    });
  }

  @override
  Future<Page<CustomerRow>> customers({String query = '', int page = 0}) async {
    page = page < 0 ? 0 : page;
    final rows = await _rpc('admin_customers', {
      'p_query': query,
      'p_page': page,
    }) as List;
    return Page(
      items: [
        for (final r in rows.take(pageSize)) CustomerRow.fromJson(r as JsonRow),
      ],
      page: page,
      hasMore: rows.length > pageSize,
    );
  }

  @override
  Future<void> setBanned(String userId, bool banned) async {
    if (!isUuid(userId)) {
      // Same answer a Customer gets, so the id check leaks nothing.
      if (await _rpc('is_admin', {}) != true) throw const PermissionException();
      throw UnavailableException(userId);
    }
    await _rpc('set_ban', {'p_user_id': userId, 'p_banned': banned});
  }

  @override
  Future<void> setShippingFee(Money fee) async {
    await _rpc('set_shipping_fee', {
      'p_fee': const MoneyConverter().toJson(fee),
    });
  }

  @override
  Future<Dashboard> dashboard() async =>
      Dashboard.fromJson(await _rpc('admin_dashboard', {}) as JsonRow);
}
