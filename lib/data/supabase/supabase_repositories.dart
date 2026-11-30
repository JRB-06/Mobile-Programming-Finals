// shortcut: stubs until issue #18 (admin) fill them in.
import '../repositories.dart';

class SupabaseAdminRepository implements AdminRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('SupabaseAdminRepository: issue #10+');
}
