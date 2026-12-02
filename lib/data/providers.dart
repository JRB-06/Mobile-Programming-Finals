import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../models/app_user.dart';
import 'fake/fake_account_repository.dart';
import 'fake/fake_admin_repository.dart';
import 'fake/fake_auth_repository.dart';
import 'fake/fake_cart_repository.dart';
import 'fake/fake_catalog_repository.dart';
import 'fake/fake_checkout_repository.dart';
import 'fake/fake_inventory_repository.dart';
import 'fake/fake_order_repository.dart';
import 'fake/fake_store.dart';
import 'local/local_db.dart';
import 'repositories.dart';
import 'supabase/supabase_account_repository.dart';
import 'supabase/supabase_admin_repository.dart';
import 'supabase/supabase_call.dart' show publicImageUrl;
import 'supabase/supabase_auth_repository.dart';
import 'supabase/supabase_cart_repository.dart';
import 'supabase/supabase_catalog_repository.dart';
import 'supabase/supabase_checkout_repository.dart';
import 'supabase/supabase_inventory_repository.dart';
import 'supabase/supabase_order_repository.dart';

const useFakeData = bool.fromEnvironment('FAKE_DATA');

final useFakeDataProvider = Provider<bool>((ref) => useFakeData);

/// One shared in-memory backend for every Fake.
final fakeStoreProvider = Provider<FakeStore>((ref) {
  final store = FakeStore.seeded();
  ref.onDispose(store.dispose);
  return store;
});

final supabaseClientProvider = Provider<SupabaseClient>(
  (ref) => Supabase.instance.client,
);

/// Opened in main() before runApp, which overrides this.
final localDbProvider = Provider<LocalDb>(
  (ref) => throw StateError('localDbProvider must be overridden in main()'),
);

final authRepositoryProvider = Provider<AuthRepository>((ref) {
  if (ref.watch(useFakeDataProvider)) {
    return FakeAuthRepository(ref.watch(fakeStoreProvider));
  }
  final repo = SupabaseAuthRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(localDbProvider),
  );
  ref.onDispose(repo.dispose);
  return repo;
});

final catalogRepositoryProvider = Provider<CatalogRepository>(
  (ref) => ref.watch(useFakeDataProvider)
      ? FakeCatalogRepository(ref.watch(fakeStoreProvider))
      : SupabaseCatalogRepository(
          ref.watch(supabaseClientProvider),
          ref.watch(localDbProvider),
        ),
);

/// Shared so Checkout clears the same Cart (and watchers) the app shows.
final _supabaseCartProvider = Provider<SupabaseCartRepository>(
  (ref) => SupabaseCartRepository(
    ref.watch(supabaseClientProvider),
    ref.watch(localDbProvider),
  ),
);

final cartRepositoryProvider = Provider<CartRepository>(
  (ref) => ref.watch(useFakeDataProvider)
      ? FakeCartRepository(ref.watch(fakeStoreProvider))
      : ref.watch(_supabaseCartProvider),
);

final checkoutRepositoryProvider = Provider<CheckoutRepository>(
  (ref) => ref.watch(useFakeDataProvider)
      ? FakeCheckoutRepository(ref.watch(fakeStoreProvider))
      : SupabaseCheckoutRepository(
          ref.watch(supabaseClientProvider),
          ref.watch(localDbProvider),
          ref.watch(_supabaseCartProvider),
        ),
);

final orderRepositoryProvider = Provider<OrderRepository>(
  (ref) => ref.watch(useFakeDataProvider)
      ? FakeOrderRepository(ref.watch(fakeStoreProvider))
      : SupabaseOrderRepository(ref.watch(supabaseClientProvider)),
);

final accountRepositoryProvider = Provider<AccountRepository>(
  (ref) => ref.watch(useFakeDataProvider)
      ? FakeAccountRepository(ref.watch(fakeStoreProvider))
      : SupabaseAccountRepository(ref.watch(supabaseClientProvider)),
);

final inventoryRepositoryProvider = Provider<InventoryRepository>(
  (ref) => ref.watch(useFakeDataProvider)
      ? FakeInventoryRepository(ref.watch(fakeStoreProvider))
      : SupabaseInventoryRepository(ref.watch(supabaseClientProvider)),
);

/// Turns a stored image path into a displayable URL.
final productImageUrlProvider = Provider<String Function(String)>((ref) {
  if (ref.watch(useFakeDataProvider)) return (path) => path;
  final client = ref.watch(supabaseClientProvider);
  return (path) => publicImageUrl(client, path);
});

final adminRepositoryProvider = Provider<AdminRepository>(
  (ref) => ref.watch(useFakeDataProvider)
      ? FakeAdminRepository(ref.watch(fakeStoreProvider))
      : SupabaseAdminRepository(ref.watch(supabaseClientProvider)),
);

final currentUserProvider = StreamProvider<AppUser?>(
  (ref) => ref.watch(authRepositoryProvider).watchUser(),
);

@visibleForTesting
bool isOnline(List<ConnectivityResult> r) =>
    r.any((c) => c != ConnectivityResult.none);

final connectivityProvider = StreamProvider<bool>((_) async* {
  final connectivity = Connectivity();
  yield isOnline(await connectivity.checkConnectivity());
  yield* connectivity.onConnectivityChanged.map(isOnline);
});
