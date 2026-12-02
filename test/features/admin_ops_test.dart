import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:los_pollos_hermanos/app/common.dart';
import 'package:los_pollos_hermanos/app/providers.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/core/order_status.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/features/admin/admin_screens.dart';
import 'package:los_pollos_hermanos/features/auth/auth_screens.dart';

Future<FakeStore> _pump(
  WidgetTester tester,
  String start, {
  bool online = true,
  List<Override> overrides = const [],
  FakeStore? store,
}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  store ??= FakeStore.seeded(latency: Duration.zero);
  store.currentUserId = SeedIds.adminId;
  final router = GoRouter(
    initialLocation: start,
    routes: [
      GoRoute(path: '/admin', builder: (_, _) => const AdminDashboardScreen()),
      GoRoute(
        path: '/admin/orders',
        builder: (_, _) => const AdminOrdersScreen(),
      ),
      GoRoute(path: '/admin/more', builder: (_, _) => const AdminMoreScreen()),
      GoRoute(path: '/auth/login', builder: (_, _) => const LoginScreen()),
      GoRoute(
        path: '/admin/orders/:orderId',
        builder: (_, _) => const AdminOrderDetailScreen(),
      ),
      GoRoute(
        path: '/admin/settings',
        builder: (_, _) => const AdminSettingsScreen(),
      ),
      GoRoute(
        path: '/admin/products',
        builder: (_, _) => const AdminProductsScreen(),
      ),
      GoRoute(
        path: '/admin/products/:productId',
        builder: (_, _) => const ProductEditorScreen(),
      ),
      GoRoute(
        path: '/admin/customers',
        builder: (_, _) => const AdminCustomersScreen(),
      ),
      GoRoute(
        path: '/admin/pharmacists',
        builder: (_, _) => const AdminPharmacistsScreen(),
      ),
      GoRoute(
        path: '/admin/categories',
        builder: (_, _) => const AdminCategoriesScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        useFakeDataProvider.overrideWithValue(true),
        fakeStoreProvider.overrideWithValue(store),
        connectivityProvider.overrideWith((_) => Stream.value(online)),
        ...overrides,
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return store;
}

void main() {
  testWidgets('More has Log out that signs out and shows Login', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/more');
    await tester.tap(find.text('Log out'));
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(store.currentUserId, isNull);
  });

  testWidgets('order opened from the list shows the customer at once', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/orders');
    await tester.tap(find.byType(ListTile).first);
    await tester.pumpAndSettle();
    expect(find.text('Order detail'), findsWidgets);
    final names = store.users.values.map((u) => u.fullName);
    expect(
      names.any((n) => find.textContaining(n).evaluate().isNotEmpty),
      isTrue,
    );
  });

  testWidgets('dashboard shows status counts, customers and low stock', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin');
    for (final status in OrderStatus.values) {
      final expected = store.orders.values
          .where((o) => o.status == status)
          .length;
      final chip = find.byWidgetPredicate(
        (w) => w is StatusChip && w.status == status,
      );
      final row = find.ancestor(of: chip, matching: find.byType(Row)).first;
      expect(
        find.descendant(of: row, matching: find.text('$expected')),
        findsOneWidget,
        reason: status.name,
      );
    }
    final customers = store.users.values.where((u) => u.role.name != 'admin');
    expect(find.text('Customers ${customers.length}'), findsOneWidget);
    expect(find.textContaining('Low stock items '), findsOneWidget);
  });

  testWidgets('dashboard shows an empty state without low stock', (
    tester,
  ) async {
    final store = FakeStore.seeded(latency: Duration.zero);
    store.variants.updateAll((_, v) => v.copyWith(stock: 100));
    await _pump(tester, '/admin', store: store);
    expect(find.text('No low-stock items'), findsOneWidget);
  });

  testWidgets('dashboard error shows Retry that reloads', (tester) async {
    var calls = 0;
    await _pump(
      tester,
      '/admin',
      overrides: [
        dashboardProvider.overrideWith((ref) {
          if (calls++ == 0) throw const OfflineException();
          return ref.watch(adminRepositoryProvider).dashboard();
        }),
      ],
    );
    expect(find.text('Retry'), findsWidgets);
    await tester.tap(find.text('Retry').first);
    await tester.pumpAndSettle();
    expect(find.text('Orders by status'), findsOneWidget);
  });

  testWidgets('paid order shows next status, Cancel and the customer', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/orders/${SeedIds.paidOrderId}');
    expect(find.text('Mark as packed'), findsOneWidget);
    expect(find.text('Cancel order'), findsOneWidget);
    final c = store.users[SeedIds.customerId]!;
    expect(find.textContaining(c.fullName), findsOneWidget);
  });

  testWidgets('cancel asks first and cancels on confirm', (tester) async {
    final store = await _pump(tester, '/admin/orders/${SeedIds.paidOrderId}');
    await tester.tap(find.widgetWithText(TextButton, 'Cancel order'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.orders[SeedIds.paidOrderId]!.status, OrderStatus.paid);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel order'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cancel order'));
    await tester.pumpAndSettle();
    expect(store.orders[SeedIds.paidOrderId]!.status, OrderStatus.cancelled);
  });

  testWidgets('delivered order has no advance or cancel button', (
    tester,
  ) async {
    await _pump(tester, '/admin/orders/${SeedIds.deliveredOrderId}');
    expect(find.textContaining('Mark as'), findsNothing);
    expect(find.text('Cancel order'), findsNothing);
  });

  testWidgets('settings shows the current fee and the new-orders note', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/settings');
    final field = tester.widget<TextField>(find.byType(TextField));
    expect(
      field.controller!.text,
      (store.shippingFee.centavos / 100).toStringAsFixed(2),
    );
    expect(find.text('Applies to new orders only'), findsOneWidget);
  });

  testWidgets('ban asks for confirmation then bans', (tester) async {
    final store = await _pump(tester, '/admin/customers');
    await tester.tap(find.text('Ban').first);
    await tester.pumpAndSettle();
    expect(find.text('Ban customer?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.users[SeedIds.customerId]!.isBanned, isFalse);
    await tester.tap(find.text('Ban').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Ban'));
    await tester.pumpAndSettle();
    expect(store.users[SeedIds.customerId]!.isBanned, isTrue);
  });

  testWidgets('unban asks for confirmation then unbans', (tester) async {
    final store = await _pump(tester, '/admin/customers');
    await tester.tap(find.text('Unban').first);
    await tester.pumpAndSettle();
    expect(find.text('Unban customer?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(store.users[SeedIds.bannedId]!.isBanned, isTrue);
    await tester.tap(find.text('Unban').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Unban'));
    await tester.pumpAndSettle();
    expect(store.users[SeedIds.bannedId]!.isBanned, isFalse);
    expect(find.text('Unban'), findsNothing);
  });

  testWidgets('pharmacist list shows archived and can unarchive', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/pharmacists');
    expect(find.textContaining('Archived'), findsWidgets);
    await tester.ensureVisible(find.text('Unarchive').first);
    await tester.tap(find.text('Unarchive').first);
    await tester.pumpAndSettle();
    expect(store.pharmacists[SeedIds.archivedPharmacistId]!.archived, isFalse);
    expect(find.text('Unarchive'), findsNothing);
    await tester.tap(find.text('Archive').first);
    await tester.pumpAndSettle();
    expect(find.text('Unarchive'), findsOneWidget);
  });

  testWidgets('deleting a product with orders offers Archive instead', (
    tester,
  ) async {
    final store = await _pump(
      tester,
      '/admin/products/${SeedIds.orderedProductId}',
    );
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete product'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Product has orders'), findsOneWidget);
    expect(store.products[SeedIds.orderedProductId], isNotNull);
    await tester.tap(find.text('Archive instead'));
    await tester.pumpAndSettle();
    expect(store.products[SeedIds.orderedProductId]!.archived, isTrue);
  });

  testWidgets('deleting an unordered product confirms then deletes', (
    tester,
  ) async {
    final store = await _pump(
      tester,
      '/admin/products/${SeedIds.unorderedProductId}',
    );
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete product'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(store.products[SeedIds.unorderedProductId], isNull);
  });

  testWidgets('archived product can be unarchived from the editor', (
    tester,
  ) async {
    final store = await _pump(
      tester,
      '/admin/products/${SeedIds.archivedProductId}',
    );
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Unarchive product'));
    await tester.pumpAndSettle();
    expect(store.products[SeedIds.archivedProductId]!.archived, isFalse);
  });

  testWidgets('deleting a category in use shows the reason and keeps it', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/categories');
    final name = store.categories[SeedIds.categoryId]!.name;
    final row = find.widgetWithText(ListTile, name);
    await tester.tap(
      find.descendant(of: row, matching: find.byIcon(Icons.delete_outline)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Move or archive its products first.'), findsOneWidget);
    expect(store.categories.containsKey(SeedIds.categoryId), isTrue);
  });

  testWidgets('category delete asks first; cancel keeps it', (tester) async {
    final store = await _pump(tester, '/admin/categories');
    final name = store.categories[SeedIds.categoryId]!.name;
    final row = find.widgetWithText(ListTile, name);
    await tester.tap(
      find.descendant(of: row, matching: find.byIcon(Icons.delete_outline)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Delete category?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Move or archive its products first.'), findsNothing);
    expect(store.categories.containsKey(SeedIds.categoryId), isTrue);
  });

  testWidgets('settings: bad fee shows inline error, nothing saved', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/settings');
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter an amount like 50.00'), findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(store.shippingFee.centavos, 5000);
  });

  testWidgets('settings: good fee saves and refreshes shippingFeeProvider', (
    tester,
  ) async {
    final store = await _pump(tester, '/admin/settings');
    final container = ProviderScope.containerOf(
      tester.element(find.byType(AdminSettingsScreen)),
    );
    await tester.enterText(find.byType(TextField), '75.50');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(store.shippingFee.centavos, 7550);
    expect(find.text('Enter an amount like 50.00'), findsNothing);
    expect(container.read(shippingFeeProvider).value?.centavos, 7550);
  });

  testWidgets('admin scaffold shows the offline banner', (tester) async {
    await _pump(tester, '/admin', online: false);
    expect(find.text("You're offline. Showing saved data."), findsOneWidget);
  });
}
