// shortcut: stubs until issues #16-#17 (inventory) and #18 (admin) fill them in.
import '../repositories.dart';

class SupabaseInventoryRepository implements InventoryRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseInventoryRepository: issue #10+');
}

class SupabaseAdminRepository implements AdminRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseAdminRepository: issue #10+');
}
