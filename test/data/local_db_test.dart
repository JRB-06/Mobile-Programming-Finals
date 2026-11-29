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

  test('clearAll on a database with no tables does not throw', () async {
    await expectLater(local.clearAll(), completes);
  });
}
