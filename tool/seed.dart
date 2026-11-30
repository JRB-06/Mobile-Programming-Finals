// Loads docs/mock-data/*.csv into Supabase. Run: dart run tool/seed.dart [--env env.test.json]
// Plain Dart VM: no flutter imports. The service key stays in the env file and is never printed.
import 'dart:convert';
import 'dart:io';

import 'package:supabase/supabase.dart';

import 'seed_csv.dart';

List<Map<String, String>> csv(String name) =>
    parseCsv(File('docs/mock-data/$name.csv').readAsStringSync());

T need<T>(Map<String, T> m, String key, String what) =>
    m[key] ?? (throw StateError('Unknown $what: $key'));

String? blankToNull(String s) => s.isEmpty ? null : s;

Future<void> main(List<String> args) async {
  final i = args.indexOf('--env');
  final envFile = i >= 0 && i + 1 < args.length ? args[i + 1] : 'env.test.json';
  final customers = <String, SupabaseClient>{};
  SupabaseClient? service;
  try {
    // Never print the parse exception: it can echo the line holding the service key.
    final Map<String, dynamic> env;
    try {
      env =
          jsonDecode(File(envFile).readAsStringSync()) as Map<String, dynamic>;
    } on Object {
      throw StateError('cannot read $envFile');
    }
    String key(String k) {
      final v = env[k];
      return v is String && v.isNotEmpty
          ? v
          : throw StateError('$envFile is missing $k');
    }

    final url = key('SUPABASE_URL');
    final anonKey = key('SUPABASE_ANON_KEY');
    service = SupabaseClient(url, key('SUPABASE_SERVICE_ROLE_KEY'));
    await seed(service, url, anonKey, customers);
  } on Object catch (e) {
    stderr.writeln('Seed failed: ${e is PostgrestException ? e.message : e}');
    exitCode = 1;
  } finally {
    await service?.dispose();
    for (final c in customers.values) {
      await c.dispose();
    }
  }
  exit(exitCode);
}

Future<void> seed(
  SupabaseClient service,
  String url,
  String anonKey,
  Map<String, SupabaseClient> customers,
) async {
  final added = <String, int>{
    for (final k in [
      'users',
      'pharmacists',
      'categories',
      'products',
      'variants',
      'addresses',
      'cards',
      'orders',
      'reviews',
    ])
      k: 0,
  };

  // Maps an identity key to a row id, inserting the row when the key is missing.
  Future<Map<String, String>> load(
    String table,
    String select,
    String Function(Map<String, dynamic>) key,
  ) async {
    final ids = <String, String>{};
    for (final r in await service.from(table).select(select)) {
      if (ids.containsKey(key(r))) {
        throw StateError(
          'Duplicate $table rows share the identity "${key(r)}"',
        );
      }
      ids[key(r)] = r['id'] as String;
    }
    return ids;
  }

  Future<String> ensure(
    String counter,
    Map<String, String> ids,
    String key,
    String table,
    Map<String, Object?> row,
  ) async {
    final known = ids[key];
    if (known != null) return known;
    final id =
        (await service.from(table).insert(row).select('id').single())['id']
            as String;
    added[counter] = added[counter]! + 1;
    return ids[key] = id;
  }

  // Users: the auth trigger creates the profile as a customer; role/phone/avatar are applied after.
  final userRows = csv('users');
  // shortcut: reads one page of users (1000) and PostgREST's default 1000-row cap; fine for mock data, page through if it grows.
  final userIds = {
    for (final u in await service.auth.admin.listUsers(perPage: 1000))
      u.email!: u.id,
  };
  for (final u in userRows) {
    var id = userIds[u['email']];
    if (id == null) {
      final created = await service.auth.admin.createUser(
        AdminUserAttributes(
          email: u['email'],
          password: u['password'],
          emailConfirm: true,
          userMetadata: {'full_name': u['full_name']},
        ),
      );
      id = userIds[u['email']!] = created.user!.id;
      added['users'] = added['users']! + 1;
    }
    await service
        .from('profiles')
        .update({
          'full_name': u['full_name'],
          'role': u['role'],
          'phone': blankToNull(u['phone']!),
          'avatar_url': blankToNull(u['avatar_url']!),
        })
        .eq('id', id);
  }

  final pharmacistIds = await load('pharmacists', 'id,name', (r) => r['name']);
  for (final p in csv('pharmacists')) {
    await ensure('pharmacists', pharmacistIds, p['name']!, 'pharmacists', {
      'name': p['name'],
      'photo_url': p['photo_url'],
      'specialty': blankToNull(p['specialty']!),
      'archived': p['archived'] == 'true',
    });
  }

  final categoryIds = await load('categories', 'id,name', (r) => r['name']);
  for (final c in csv('categories')) {
    await ensure('categories', categoryIds, c['name']!, 'categories', {
      'name': c['name'],
      'icon': blankToNull(c['icon']!),
    });
  }

  final productIds = await load('products', 'id,name', (r) => r['name']);
  for (final p in csv('products')) {
    final id = await ensure('products', productIds, p['name']!, 'products', {
      'name': p['name'],
      'description': p['description'],
      'category_id': need(categoryIds, p['category']!, 'category'),
      'pharmacist_id': need(pharmacistIds, p['pharmacist']!, 'pharmacist'),
    });
    final hasImages =
        (await service
                .from('product_images')
                .select('id')
                .eq('product_id', id)
                .limit(1))
            .isNotEmpty;
    if (!hasImages) {
      final urls = p['image_urls']!
          .split('|')
          .where((u) => u.isNotEmpty)
          .toList();
      if (urls.isNotEmpty) {
        await service.from('product_images').insert([
          for (var n = 0; n < urls.length; n++)
            {'product_id': id, 'path': urls[n], 'sort_order': n},
        ]);
      }
    }
  }

  // Variants are keyed by product name here so orders.csv rows resolve without ids.
  final nameOf = {for (final e in productIds.entries) e.value: e.key};
  final variantIds = await load(
    'product_variants',
    'id,product_id,purity,size_label',
    (r) => variantKey(
      nameOf[r['product_id']] ?? r['product_id'] as String,
      r['purity'] as num,
      r['size_label'] as String,
    ),
  );
  for (final v in csv('variants')) {
    final key = variantKey(v['product_name']!, v['purity']!, v['size_label']!);
    await ensure('variants', variantIds, key, 'product_variants', {
      'product_id': need(productIds, v['product_name']!, 'product'),
      'purity': double.parse(v['purity']!),
      'size_label': v['size_label'],
      'price': v['price'],
      'stock': int.parse(v['stock']!),
    });
  }

  final addressIds = await load(
    'addresses',
    'id,user_id,label',
    (r) => '${r['user_id']}|${r['label']}',
  );
  for (final a in csv('addresses')) {
    final uid = need(userIds, a['user_email']!, 'user email');
    await ensure('addresses', addressIds, '$uid|${a['label']}', 'addresses', {
      'user_id': uid,
      'label': a['label'],
      'line1': a['line1'],
      'line2': blankToNull(a['line2']!),
      'city': a['city'],
      'province': a['province'],
      'postal_code': a['postal_code'],
      'country': a['country'],
      'is_default': a['is_default'] == 'true',
    });
  }

  final cardIds = await load(
    'cards',
    'id,user_id,last4',
    (r) => '${r['user_id']}|${r['last4']}',
  );
  for (final c in csv('cards')) {
    final uid = need(userIds, c['user_email']!, 'user email');
    await ensure('cards', cardIds, '$uid|${c['last4']}', 'cards', {
      'user_id': uid,
      'brand': c['brand'],
      'last4': c['last4'],
      'exp_month': int.parse(c['exp_month']!),
      'exp_year': int.parse(c['exp_year']!),
      'is_default': c['is_default'] == 'true',
    });
  }

  // Orders and reviews go through the RPCs as the customer, so money and stock rules stay in the DB.
  final passwords = {for (final u in userRows) u['email']!: u['password']!};
  Future<SupabaseClient> customer(String email) async {
    final cached = customers[email];
    if (cached != null) return cached;
    final c = SupabaseClient(
      url,
      anonKey,
      authOptions: const AuthClientOptions(autoRefreshToken: false),
    );
    await c.auth.signInWithPassword(
      email: email,
      password: need(passwords, email, 'user email'),
    );
    return customers[email] = c;
  }

  final items = csv('order_items');
  final orderIds = <String, String>{};
  for (final o in csv('orders')) {
    final ref = o['order_ref']!;
    final id = orderIds[ref] = seedOrderId(ref);
    final exists =
        await service.from('orders').select('id').eq('id', id).maybeSingle() !=
        null;
    final email = o['customer_email']!;
    final uid = need(userIds, email, 'user email');
    final lines = [
      for (final it in items.where((it) => it['order_ref'] == ref))
        {
          'variant_id': need(
            variantIds,
            variantKey(it['product_name']!, it['purity']!, it['size_label']!),
            'variant (${it['product_name']} ${it['purity']} ${it['size_label']})',
          ),
          'qty': int.parse(it['qty']!),
        },
    ];
    if (lines.isEmpty) {
      throw StateError('Order $ref has no rows in order_items.csv');
    }
    final addressId = need(
      addressIds,
      '$uid|${o['address_label']}',
      'address label of $ref',
    );
    final cardId = need(
      cardIds,
      '$uid|${o['card_last4']}',
      'card last4 of $ref',
    );
    if (!exists) {
      await (await customer(email)).rpc(
        'place_order',
        params: {
          'order_id': id,
          'items': lines,
          'address_id': addressId,
          'card_id': cardId,
        },
      );
      added['orders'] = added['orders']! + 1;
    }
    // Runs every time (safe to repeat), so a run that died after place_order heals; a seed resets demo orders to the CSV state.
    // shortcut: set_order_status is admin-only and stepwise, so seeded history is written directly; a cancelled seed order does not restore stock.
    await service
        .from('orders')
        .update({
          'status': o['status'],
          'created_at': o['created_at'],
          'status_updated_at': o['created_at'],
        })
        .eq('id', id);
  }

  // shortcut: a review finds its item by order + product name, so one order can't hold two variants of a reviewed product; add purity/size to reviews.csv if it must.
  for (final r in csv('reviews')) {
    final orderId = need(orderIds, r['order_ref']!, 'order_ref');
    final item = await service
        .from('order_items')
        .select('id')
        .eq('order_id', orderId)
        .eq('product_name', r['product_name']!)
        .maybeSingle();
    if (item == null) {
      throw StateError(
        'No order item ${r['product_name']} in ${r['order_ref']}',
      );
    }
    final done = await service
        .from('reviews')
        .select('id')
        .eq('order_item_id', item['id'])
        .maybeSingle();
    if (done != null) continue;
    await (await customer(r['customer_email']!)).rpc(
      'review_order_item',
      params: {
        'order_item_id': item['id'],
        'rating': int.parse(r['rating']!),
        'comment': r['comment'],
      },
    );
    added['reviews'] = added['reviews']! + 1;
  }

  stdout.writeln(
    'Seeded: ${added['users']} users, ${added['pharmacists']} pharmacists, ${added['categories']} categories, '
    '${added['products']} products, ${added['variants']} variants, ${added['addresses']} addresses, '
    '${added['cards']} cards, ${added['orders']} orders, ${added['reviews']} reviews',
  );
}
