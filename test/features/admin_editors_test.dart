import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/features/admin/admin_screens.dart';

Widget _list(String title) => Scaffold(body: Text(title));

Future<FakeStore> _pump(
  WidgetTester tester,
  String start, {
  Duration latency = Duration.zero,
  bool admin = true,
  bool settle = true,
}) async {
  final store = FakeStore.seeded(latency: latency)
    ..currentUserId = admin ? SeedIds.adminId : null;
  final router = GoRouter(
    initialLocation: start,
    routes: [
      GoRoute(path: '/admin', builder: (_, __) => const AdminDashboardScreen()),
      GoRoute(
        path: '/admin/products',
        builder: (_, __) => _list('products list'),
      ),
      GoRoute(
        path: '/admin/products/new',
        builder: (_, __) => const ProductEditorScreen(),
      ),
      GoRoute(
        path: '/admin/products/:productId',
        builder: (_, __) => const ProductEditorScreen(),
      ),
      GoRoute(
        path: '/admin/pharmacists',
        builder: (_, __) => _list('pharmacists list'),
      ),
      GoRoute(
        path: '/admin/pharmacists/:pharmacistId',
        builder: (_, __) => const PharmacistEditorScreen(),
      ),
      GoRoute(
        path: '/admin/categories',
        builder: (_, __) => _list('categories list'),
      ),
      GoRoute(
        path: '/admin/categories/:categoryId',
        builder: (_, __) => const CategoryEditorScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        useFakeDataProvider.overrideWithValue(true),
        fakeStoreProvider.overrideWithValue(store),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
  }
  return store;
}

String _fieldText(WidgetTester tester, String label) => tester
    .widget<TextField>(find.widgetWithText(TextField, label))
    .controller!
    .text;

void main() {
  testWidgets('product editor loads by id when extra is missing', (
    tester,
  ) async {
    final store = FakeStore.seeded(latency: Duration.zero);
    final p = store.products.values.first;
    await _pump(tester, '/admin/products/${p.id}');
    expect(_fieldText(tester, 'Name'), p.name);
    final save = find.widgetWithText(FilledButton, 'Save').last;
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
  });

  testWidgets('dashboard low stock item opens the filled product editor', (
    tester,
  ) async {
    await _pump(tester, '/admin');
    final tile = find.byType(ListTile).first;
    final name = (tester.widget<ListTile>(tile).title as Text).data!;
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    expect(_fieldText(tester, 'Name'), name);
  });

  testWidgets('saving a restock lowers the dashboard Low stock items count', (
    tester,
  ) async {
    await _pump(tester, '/admin');
    int count() => int.parse(
      RegExp(r'Low stock items (\d+)')
          .firstMatch(
            tester
                .widgetList<Text>(find.textContaining('Low stock items '))
                .first
                .data!,
          )!
          .group(1)!,
    );
    final before = count();
    expect(before, greaterThan(0));
    final tile = find.byType(ListTile).first;
    await tester.ensureVisible(tile);
    await tester.tap(tile);
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
    for (final f
        in find.widgetWithText(TextField, 'Stock').evaluate().toList()) {
      await tester.enterText(find.byWidget(f.widget), '100');
    }
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    expect(find.text('Dashboard'), findsWidgets);
    expect(count(), lessThan(before));
  });

  testWidgets('pharmacist editor loads by id', (tester) async {
    final ph = FakeStore.seeded().pharmacists.values.first;
    await _pump(tester, '/admin/pharmacists/${ph.id}');
    expect(_fieldText(tester, 'Name'), ph.name);
  });

  testWidgets('category editor loads by id', (tester) async {
    final c = FakeStore.seeded().categories.values.first;
    await _pump(tester, '/admin/categories/${c.id}');
    expect(_fieldText(tester, 'Name'), c.name);
  });

  testWidgets('unknown product id shows error with retry and no Save', (
    tester,
  ) async {
    await _pump(tester, '/admin/products/does-not-exist');
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Save'), findsNothing);
  });

  Future<void> scrollToBottom(WidgetTester tester) async {
    for (var i = 0; i < 4; i++) {
      await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
      await tester.pumpAndSettle();
    }
  }

  testWidgets(
    'save from the Low Stock tile lands on the dashboard and updates the store',
    (tester) async {
      final store = await _pump(tester, '/admin');
      final tile = find.byType(ListTile).first;
      final name = (tester.widget<ListTile>(tile).title as Text).data!;
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Renamed');
      await scrollToBottom(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Low stock'), findsOneWidget);
      expect(store.products.values.any((p) => p.name == 'Renamed'), isTrue);
      expect(store.products.values.any((p) => p.name == name), isFalse);
    },
  );

  testWidgets('slow load shows a spinner and no Save button', (tester) async {
    final p = FakeStore.seeded().products.values.first;
    await _pump(
      tester,
      '/admin/products/${p.id}',
      latency: const Duration(milliseconds: 500),
      settle: false,
    );
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(find.text('Save'), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('Retry reloads after a failed load', (tester) async {
    final p = FakeStore.seeded().products.values.first;
    final store = await _pump(tester, '/admin/products/${p.id}', admin: false);
    expect(find.text('Retry'), findsOneWidget);
    store.currentUserId = SeedIds.adminId;
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(_fieldText(tester, 'Name'), p.name);
  });

  testWidgets('new product still creates a product', (tester) async {
    final store = await _pump(tester, '/admin/products/new');
    final before = store.products.length;
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Brand new');
    await tester.tap(find.text('Pharmacist (required)'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(store.pharmacists.values.first.name).last);
    await tester.pumpAndSettle();
    await scrollToBottom(tester);
    await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(store.products.length, before + 1);
    expect(find.text('products list'), findsOneWidget);
  });

  testWidgets('archive from the editor navigates without error', (
    tester,
  ) async {
    final p = FakeStore.seeded().products.values.first;
    final store = await _pump(tester, '/admin/products/${p.id}');
    await scrollToBottom(tester);
    await tester.tap(find.text('Archive product'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('products list'), findsOneWidget);
    expect(store.products[p.id]!.archived, isTrue);
  });
}
