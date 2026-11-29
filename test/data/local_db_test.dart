import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  setUpAll(() => sqfliteFfiInit());

  late LocalDb local;

  setUp(() async {
    local = await LocalDb.open(
      path: inMemoryDatabasePath,
      factory: databaseFactoryFfi,
    );
  });

  tearDown(() => local.close());

  test('clearAll empties every table and keeps the tables', () async {
    await local.db.execute('CREATE TABLE cart (id TEXT PRIMARY KEY)');
    await local.db.execute('CREATE TABLE cache (id TEXT PRIMARY KEY)');
    await local.db.insert('cart', {'id': 'a'});
    await local.db.insert('cache', {'id': 'b'});

    await local.clearAll();

    expect(await local.db.query('cart'), isEmpty);
    expect(await local.db.query('cache'), isEmpty);
    final tables = await local.db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' "
      "AND name IN ('cart', 'cache') ORDER BY name",
    );
    expect(tables.map((r) => r['name']), ['cache', 'cart']);
  });

  test('upgrading a v1 database adds the cart tables', () async {
    final path =
        '${Directory.systemTemp.path}/v1_${DateTime.now().microsecondsSinceEpoch}.db';
    addTearDown(() => databaseFactoryFfi.deleteDatabase(path));
    final v1 = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute(
          'CREATE TABLE cached_categories (id TEXT PRIMARY KEY, json TEXT NOT NULL)',
        ),
      ),
    );
    await v1.close();

    final up = await LocalDb.open(path: path, factory: databaseFactoryFfi);
    addTearDown(up.close);
    expect(await up.db.query('cart_items'), isEmpty);
    expect(await up.db.query('cached_settings'), isEmpty);
  });

  test('clearAll on a database with no tables does not throw', () async {
    await expectLater(local.clearAll(), completes);
  });
}
