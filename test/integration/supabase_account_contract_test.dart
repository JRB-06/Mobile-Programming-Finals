@Tags(['integration'])
library;

import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_account_repository.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/models/account.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_cart_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_catalog_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_inventory_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_admin_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../contract/account_contract.dart';
import '../contract/contract_env.dart';
import 'supabase_env.dart';
import 'test_backend.dart';

late SupabaseEnv _env;
late String _customerId;
late String _bannedId;
final _clients = <SupabaseClient>[];
final _repos = <SupabaseAuthRepository>[];
final _dbs = <LocalDb>[];

Future<ContractEnv> _make() async {
  final db = await openMemoryDb();
  final client = _env.anon();
  final auth = SupabaseAuthRepository(client, db);
  _clients.add(client);
  _repos.add(auth);
  _dbs.add(db);
  final cart = SupabaseCartRepository(client, db);
  return ContractEnv(
    auth: auth,
    catalog: SupabaseCatalogRepository(client, db),
    cart: cart,
    checkout: SupabaseCheckoutRepository(client, db, cart),
    orders: SupabaseOrderRepository(client),
    account: SupabaseAccountRepository(client),
    inventory: SupabaseInventoryRepository(client),
    admin: SupabaseAdminRepository(client),
  );
}

/// Both users back to the Fake seed, under the Fake's row ids.
Future<void> _reseed() async {
  final db = _env.service;
  for (final uid in [_customerId, _bannedId]) {
    await db.from('addresses').delete().eq('user_id', uid);
    await db.from('cards').delete().eq('user_id', uid);
  }
  Map<String, Object?> address(String id, String uid, String label, bool d) => {
    'id': id,
    'user_id': uid,
    'label': label,
    'line1': '12 Sample Street',
    'city': 'Quezon City',
    'province': 'Metro Manila',
    'postal_code': '1100',
    'is_default': d,
  };
  Map<String, Object?> card(String id, String uid, String last4, bool d) => {
    'id': id,
    'user_id': uid,
    'brand': 'visa',
    'last4': last4,
    'exp_month': 12,
    'exp_year': 2030,
    'is_default': d,
  };
  await db.from('addresses').insert([
    address(SeedIds.customerAddressId, _customerId, 'Home', true),
    address(SeedIds.customerSecondAddressId, _customerId, 'Work', false),
    address(SeedIds.bannedAddressId, _bannedId, 'Home', true),
  ]);
  await db.from('cards').insert([
    card(SeedIds.goodCardId, _customerId, '4242', true),
    card(SeedIds.declinedCardId, _customerId, '0002', false),
    card(SeedIds.bannedCardId, _bannedId, '4242', true),
  ]);
  await db
      .from('profiles')
      .update({'full_name': 'Cleo Customer', 'phone': null, 'avatar_url': null})
      .eq('id', _customerId);
}

Future<SupabaseClient> _signedIn(String email) async {
  final client = _env.anon();
  _clients.add(client);
  await client.auth.signInWithPassword(
    email: email,
    password: SeedIds.password,
  );
  return client;
}

void main() {
  final skip = TestBackend.hasEnvFile ? null : 'env.test.json not found';

  setUpAll(() async {
    if (skip != null) return;
    _env = await SupabaseEnv.load();
    _customerId = await _env.ensureUser(SeedIds.customerEmail);
    _bannedId = await _env.ensureUser(SeedIds.bannedEmail);
  });

  setUp(() async {
    if (skip == null) await _reseed();
  });

  tearDownAll(() async {
    if (skip != null) return;
    final bucket = _env.service.storage.from('avatars');
    final objects = await bucket.list(path: _customerId);
    if (objects.isNotEmpty) {
      await bucket.remove([for (final o in objects) '$_customerId/${o.name}']);
    }
    await _env.service
        .from('profiles')
        .update({'avatar_url': null})
        .eq('id', _customerId);
    for (final r in _repos) {
      await r.dispose();
    }
    for (final c in _clients) {
      await c.dispose();
    }
    for (final d in _dbs) {
      await d.close();
    }
    await _env.dispose();
  });

  group('SupabaseAccountRepository', () {
    accountContract(_make);

    test("Customer B cannot read or change Customer A's rows", () async {
      final b = await _signedIn(SeedIds.bannedEmail);
      expect(
        await b.from('addresses').select().eq('user_id', _customerId),
        isEmpty,
      );
      expect(
        await b.from('cards').select().eq('user_id', _customerId),
        isEmpty,
      );
      expect(await b.from('profiles').select().eq('id', _customerId), isEmpty);
      final changed = await b
          .from('profiles')
          .update({'full_name': 'Hacked'})
          .eq('id', _customerId)
          .select();
      expect(changed, isEmpty);
      final a = await _env.service
          .from('profiles')
          .select('full_name')
          .eq('id', _customerId)
          .single();
      expect(a['full_name'], isNot('Hacked'));
    });

    test("Customer B cannot write A's rows or read A's avatar", () async {
      final b = await _signedIn(SeedIds.bannedEmail);
      final svc = _env.service;
      await b
          .from('addresses')
          .update({'label': 'Hacked'})
          .eq('id', SeedIds.customerAddressId);
      await b.from('cards').delete().eq('id', SeedIds.goodCardId);
      await b
          .from('addresses')
          .delete()
          .eq('id', SeedIds.customerSecondAddressId);
      await expectLater(
        b.from('cards').insert({
          'user_id': _customerId,
          'brand': 'visa',
          'last4': '1111',
          'exp_month': 12,
          'exp_year': 2099,
        }),
        throwsA(isA<PostgrestException>()),
      );
      await b
          .from('cards')
          .update({'is_default': true})
          .eq('id', SeedIds.declinedCardId);
      await expectLater(
        b.from('addresses').insert({
          'user_id': _customerId,
          'label': 'Evil',
          'line1': 'x',
          'city': 'x',
          'province': 'x',
          'postal_code': '0000',
        }),
        throwsA(isA<PostgrestException>()),
      );
      final path = '$_customerId/avatar';
      await svc.storage
          .from('avatars')
          .uploadBinary(
            path,
            Uint8List.fromList([1, 2, 3]),
            fileOptions: const FileOptions(upsert: true),
          );
      await expectLater(
        b.storage.from('avatars').download(path),
        throwsA(isA<StorageException>()),
      );

      final address = await svc
          .from('addresses')
          .select('label')
          .eq('id', SeedIds.customerAddressId)
          .single();
      expect(address['label'], 'Home');
      final cards = {
        for (final c
            in await svc.from('cards').select().eq('user_id', _customerId))
          c['id']: c['is_default'],
      };
      expect(cards, {SeedIds.goodCardId: true, SeedIds.declinedCardId: false});
      expect(
        await svc.from('addresses').select().eq('user_id', _customerId),
        hasLength(2),
      );
      final objects = await svc.storage.from('avatars').list(path: _customerId);
      expect(objects.map((o) => o.name), contains('avatar'));
    });

    test(
      'a non-uuid id is a permission error or a no-op, not Unknown',
      () async {
        final env = await _make();
        await env.signInAs(SeedIds.customerEmail);
        const input = AddressInput(
          id: 'nope',
          label: 'L',
          line1: 'x',
          city: 'x',
          province: 'x',
          postalCode: '0000',
        );
        await expectLater(
          env.account.saveAddress(input),
          throwsA(isA<PermissionException>()),
        );
        await expectLater(
          env.account.setDefaultCard('nope'),
          throwsA(isA<PermissionException>()),
        );
        await env.account.deleteAddress('nope');
        await env.account.deleteCard('nope');
      },
    );

    test('a saved card row has no number and no CVV', () async {
      final env = await _make();
      await env.signInAs(SeedIds.customerEmail);
      final card = await env.account.addCard(
        const CardInput(
          number: '5555 5555 5555 4444',
          expMonth: 6,
          expYear: 2099,
          cvv: '321',
        ),
      );
      final row = await _env.service
          .from('cards')
          .select()
          .eq('id', card.id)
          .single();
      expect(
        row.keys,
        unorderedEquals([
          'id',
          'user_id',
          'brand',
          'last4',
          'exp_month',
          'exp_year',
          'is_default',
        ]),
      );
      expect(row['brand'], 'mastercard');
      expect(row['last4'], '4444');
    });

    test(
      'the avatar lands in the own folder; another User cannot write there',
      () async {
        final env = await _make();
        await env.signInAs(SeedIds.customerEmail);
        final dir = Directory.systemTemp.createTempSync('pollos_avatar_');
        addTearDown(() => dir.deleteSync(recursive: true));
        final file = File('${dir.path}/me.png')
          ..writeAsBytesSync([0x89, 0x50, 0x4E, 0x47]);
        final user = await env.account.updateProfile(avatar: file);
        expect(user.avatarUrl, isNotNull);

        final mine = await _env.service.storage
            .from('avatars')
            .list(path: _customerId);
        expect(mine.map((o) => o.name), contains('avatar'));
        final jpg = File('${dir.path}/me.jpg')
          ..writeAsBytesSync([0xFF, 0xD8, 0xFF, 0xE0]);
        await env.account.updateProfile(avatar: jpg);
        final after = await _env.service.storage
            .from('avatars')
            .list(path: _customerId);
        expect(after.where((o) => o.name.startsWith('avatar')), hasLength(1));

        final b = await _signedIn(SeedIds.bannedEmail);
        await expectLater(
          b.storage
              .from('avatars')
              .uploadBinary(
                '$_customerId/evil.png',
                Uint8List.fromList([1, 2, 3]),
              ),
          throwsA(isA<StorageException>()),
        );
      },
    );
  }, skip: skip);
}
