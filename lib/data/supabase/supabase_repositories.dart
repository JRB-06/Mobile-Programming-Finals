// shortcut: stubs until issue #7 (fakes) / #10+ (Supabase) fill them in.
import '../repositories.dart';

class SupabaseCatalogRepository implements CatalogRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseCatalogRepository: issue #10+');
}

class SupabaseCartRepository implements CartRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseCartRepository: issue #10+');
}

class SupabaseCheckoutRepository implements CheckoutRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseCheckoutRepository: issue #10+');
}

class SupabaseOrderRepository implements OrderRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseOrderRepository: issue #10+');
}

class SupabaseAccountRepository implements AccountRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseAccountRepository: issue #10+');
}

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
