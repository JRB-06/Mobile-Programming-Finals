import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

/// Thin wrapper over the local sqflite database: cart, drafts and cache.
class LocalDb {
  LocalDb(this.db);

  final Database db;

  static Future<LocalDb> open({String? path, DatabaseFactory? factory}) async {
    final f = factory ?? databaseFactory;
    final file = path ?? join(await f.getDatabasesPath(), 'pollos.db');
    return LocalDb(await f.openDatabase(file));
  }

  /// Deletes every row of every table. The tables themselves are kept.
  Future<void> clearAll() => db.transaction((txn) async {
        final tables = await txn.rawQuery(
          "SELECT name FROM sqlite_master WHERE type = 'table'",
        );
        for (final row in tables) {
          final name = row['name']! as String;
          if (name.startsWith('sqlite_') || name == 'android_metadata') continue;
          await txn.execute('DELETE FROM "$name"');
        }
      });

  Future<void> close() => db.close();
}
