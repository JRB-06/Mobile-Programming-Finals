import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/app_exception.dart';
import '../../core/card_validator.dart';
import '../../models/account.dart';
import '../../models/app_user.dart';
import '../repositories.dart';
import 'supabase_call.dart';

const _addressCols =
    'id, label, line1, line2, city, province, postal_code, country, is_default';
const _cardCols = 'id, brand, last4, exp_month, exp_year, is_default';

/// Every query filters on the signed-in user's id; RLS enforces it again.
class SupabaseAccountRepository implements AccountRepository {
  SupabaseAccountRepository(this._client);

  final SupabaseClient _client;

  User get _user =>
      _client.auth.currentUser ?? (throw const PermissionException());

  @override
  Future<AppUser> updateProfile({
    String? fullName,
    String? phone,
    File? avatar,
  }) async {
    final user = _user;
    final uid = user.id;
    return guardCall(() async {
      final changes = <String, Object?>{
        'full_name': ?fullName?.trim(),
        'phone': ?phone,
      };
      if (avatar != null) {
        // One fixed name, so a new file type replaces the old object.
        final path = '$uid/avatar';
        final bucket = _client.storage.from('avatars');
        await bucket.uploadBinary(
          path,
          await avatar.readAsBytes(),
          fileOptions: FileOptions(
            upsert: true,
            contentType: _mimeOf(avatar.path),
          ),
        );
        // shortcut: a 1-year signed URL is stored in avatar_url; sign on read if avatars must expire sooner.
        changes['avatar_url'] = await bucket.createSignedUrl(
          path,
          60 * 60 * 24 * 365,
        );
      }
      final profiles = _client.from('profiles');
      final row = changes.isEmpty
          ? await profiles.select().eq('id', uid).single()
          : await profiles.update(changes).eq('id', uid).select().single();
      return appUserFromRow(row, user);
    });
  }

  @override
  Future<List<Address>> addresses() async {
    final user = _user;
    final uid = user.id;
    return guardCall(() async {
      final rows = await _client
          .from('addresses')
          .select(_addressCols)
          .eq('user_id', uid)
          .order('is_default', ascending: false)
          .order('id')
          .retry(enabled: false, requestTimeout: readTimeout);
      return [for (final r in rows) Address.fromJson(r)];
    });
  }

  @override
  Future<Address> saveAddress(AddressInput a) async {
    final user = _user;
    final uid = user.id;
    if (a.id != null && !isUuid(a.id!)) throw const PermissionException();
    return guardCall(() async {
      final fields = {
        'label': a.label,
        'line1': a.line1,
        'line2': a.line2,
        'city': a.city,
        'province': a.province,
        'postal_code': a.postalCode,
        'country': a.country,
        'is_default': a.isDefault,
      };
      final table = _client.from('addresses');
      final JsonRow row;
      if (a.id == null) {
        row = await table
            .insert({...fields, 'user_id': uid})
            .select(_addressCols)
            .single();
      } else {
        final rows = await table
            .update(fields)
            .eq('id', a.id!)
            .eq('user_id', uid)
            .select(_addressCols);
        if (rows.isEmpty) throw const PermissionException();
        row = rows.single;
      }
      final saved = Address.fromJson(row);
      if (saved.isDefault) {
        // shortcut: two requests, not atomic; a failure between them can leave two defaults. Move into an RPC if that shows up.
        await table
            .update({'is_default': false})
            .eq('user_id', uid)
            .neq('id', saved.id);
      }
      return saved;
    });
  }

  @override
  Future<void> deleteAddress(String id) async {
    final user = _user;
    final uid = user.id;
    if (!isUuid(id)) return;
    return guardCall(() async {
      await _client.from('addresses').delete().eq('id', id).eq('user_id', uid);
    });
  }

  @override
  Future<List<SavedCard>> cards() async {
    final user = _user;
    final uid = user.id;
    return guardCall(() async {
      final rows = await _client
          .from('cards')
          .select(_cardCols)
          .eq('user_id', uid)
          .order('is_default', ascending: false)
          .order('id')
          .retry(enabled: false, requestTimeout: readTimeout);
      return [for (final r in rows) SavedCard.fromJson(r)];
    });
  }

  @override
  Future<SavedCard> addCard(CardInput c) async {
    final user = _user;
    final uid = user.id;
    final check = checkCard(c.number, c.expMonth, c.expYear, c.cvv);
    if (check is CardInvalid) {
      throw ValidationException(check.field.name, check.message);
    }
    final valid = check as CardValid;
    return guardCall(() async {
      // Only brand, last4 and expiry leave this method.
      final row = await _client
          .from('cards')
          .insert({
            'user_id': uid,
            'brand': valid.brand.name,
            'last4': valid.last4,
            'exp_month': c.expMonth,
            'exp_year': c.expYear < 100 ? 2000 + c.expYear : c.expYear,
          })
          .select(_cardCols)
          .single();
      return SavedCard.fromJson(row);
    });
  }

  @override
  Future<void> deleteCard(String id) async {
    final user = _user;
    final uid = user.id;
    if (!isUuid(id)) return;
    return guardCall(() async {
      await _client.from('cards').delete().eq('id', id).eq('user_id', uid);
    });
  }

  @override
  Future<void> setDefaultCard(String id) async {
    final user = _user;
    final uid = user.id;
    if (!isUuid(id)) throw const PermissionException();
    return guardCall(() async {
      final table = _client.from('cards');
      final rows = await table
          .update({'is_default': true})
          .eq('id', id)
          .eq('user_id', uid)
          .select('id');
      if (rows.isEmpty) throw const PermissionException();
      // shortcut: two requests, not atomic; a failure between them can leave two defaults. Move into an RPC if that shows up.
      await table
          .update({'is_default': false})
          .eq('user_id', uid)
          .neq('id', id);
    });
  }
}

String _mimeOf(String path) => switch (path.toLowerCase().split('.').last) {
  'png' => 'image/png',
  'webp' => 'image/webp',
  'gif' => 'image/gif',
  _ => 'image/jpeg',
};
