import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/fake/fake_inventory_repository.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/features/admin/admin_screens.dart';
import 'package:los_pollos_hermanos/models/inventory.dart';

/// Records every ProductInput; can fail the first image-carrying save after
/// uploading only [uploadBeforeFail] of the new images.
class _Recording extends FakeInventoryRepository {
  _Recording(
    super.store, {
    this.failFirst = false,
    this.uploadBeforeFail = 0,
    this.failRemove = false,
    this.hideVariants = false,
    this.failReload = false,
  });
  final bool hideVariants;
  final bool failReload;
  var _reads = 0;
  var _armed = false;
  final bool failRemove;
  final bool failFirst;
  final int uploadBeforeFail;
  final inputs = <ProductInput>[];
  var _failed = false;

  @override
  Future<ManagedProduct> getProduct(String id) async {
    // After a partial save the first read(s) return no variants.
    if (failReload && _armed && _reads++ == 0) throw const OfflineException();
    return super.getProduct(id);
  }

  @override
  Future<ManagedProduct> saveProduct(ProductInput input) async {
    inputs.add(input);
    if (hideVariants && !_failed && input.newImages.isNotEmpty) {
      _failed = true;
      final saved = await super.saveProduct(
        input.copyWith(newImages: input.newImages.take(1).toList()),
      );
      _armed = true;
      throw PartialSaveException(saved.copyWith(variants: []));
    }
    if (failRemove && !_failed && input.removedImages.isNotEmpty) {
      // The delete step fails: rows saved, nothing removed, nothing uploaded.
      _failed = true;
      final saved = await super.saveProduct(
        input.copyWith(removedImages: [], newImages: []),
      );
      throw PartialSaveException(saved);
    }
    if (failFirst && !_failed && input.newImages.isNotEmpty) {
      _failed = true;
      final saved = await super.saveProduct(
        input.copyWith(
          newImages: input.newImages.take(uploadBeforeFail).toList(),
        ),
      );
      throw PartialSaveException(saved);
    }
    return super.saveProduct(input);
  }
}

File _f(String name) => File('/tmp/$name');

Future<(FakeStore, _Recording)> _pump(
  WidgetTester tester, {
  required List<String>? images,
  List<File> picks = const [],
  bool failFirst = false,
  int uploadBeforeFail = 0,
  bool failRemove = false,
  bool hideVariants = false,
  bool failReload = false,
  Duration latency = Duration.zero,
}) async {
  final store = FakeStore.seeded(latency: latency)
    ..currentUserId = SeedIds.adminId;
  final p = store.products.values.first;
  if (images != null) store.products[p.id] = p.copyWith(images: images);
  final repo = _Recording(
    store,
    failFirst: failFirst,
    uploadBeforeFail: uploadBeforeFail,
    failRemove: failRemove,
    hideVariants: hideVariants,
    failReload: failReload,
  );
  final queue = [...picks];
  final router = GoRouter(
    initialLocation: images == null
        ? '/admin/products/new'
        : '/admin/products/${p.id}',
    routes: [
      GoRoute(
        path: '/admin/products',
        builder: (_, __) => const Scaffold(body: Text('products list')),
      ),
      GoRoute(
        path: '/admin/products/new',
        builder: (_, __) => const ProductEditorScreen(),
      ),
      GoRoute(
        path: '/admin/products/:productId',
        builder: (_, __) => const ProductEditorScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: [
        useFakeDataProvider.overrideWithValue(true),
        fakeStoreProvider.overrideWithValue(store),
        inventoryRepositoryProvider.overrideWithValue(repo),
        productImagePickerProvider.overrideWithValue(
          () async => queue.isEmpty ? null : queue.removeAt(0),
        ),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
  return (store, repo);
}

Finder get _addButton => find.ancestor(
  of: find.textContaining('Add image'),
  matching: find.byType(TextButton),
);

Future<void> _add(WidgetTester tester) async {
  await tester.tap(_addButton);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) async {
  for (var i = 0; i < 4; i++) {
    await tester.drag(find.byType(ListView).last, const Offset(0, -3000));
    await tester.pumpAndSettle();
  }
  await tester.tap(find.widgetWithText(FilledButton, 'Save').last);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('add up to 5 images then the add button disables', (t) async {
    await _pump(
      t,
      images: ['products/x/a.jpg', 'products/x/b.jpg', 'products/x/c.jpg'],
      picks: [_f('d.jpg'), _f('e.jpg'), _f('f.jpg')],
    );
    expect(find.byTooltip('Remove image'), findsNWidgets(3));
    await _add(t);
    expect(tester(t, _addButton).onPressed, isNotNull);
    await _add(t);
    expect(find.byTooltip('Remove image'), findsNWidgets(5));
    expect(tester(t, _addButton).onPressed, isNull);
    expect(find.text('Main'), findsOneWidget);
  });

  testWidgets('remove and reorder send removedImages and imageOrder', (
    t,
  ) async {
    final (store, repo) = await _pump(
      t,
      images: ['products/x/a.jpg', 'products/x/b.jpg', 'products/x/c.jpg'],
    );
    final id = store.products.values.first.id;
    await t.tap(find.byTooltip('Move right').first); // a <-> b
    await t.pump();
    await t.tap(find.byTooltip('Remove image').last); // c
    await t.pump();
    await _save(t);
    final input = repo.inputs.single;
    expect(input.imageOrder, ['products/x/b.jpg', 'products/x/a.jpg']);
    expect(input.removedImages, ['products/x/c.jpg']);
    expect(input.newImages, isEmpty);
    expect(store.products[id]!.images, [
      'products/x/b.jpg',
      'products/x/a.jpg',
    ]);
    expect(find.text('products list'), findsOneWidget);
  });

  testWidgets(
    'partial failure shows the message; Retry upload sends only the missing image',
    (t) async {
      final (store, repo) = await _pump(
        t,
        images: ['products/x/a.jpg'],
        picks: [_f('n1.jpg'), _f('n2.jpg')],
        failFirst: true,
        uploadBeforeFail: 1,
      );
      final id = store.products.values.first.id;
      await _add(t);
      await _add(t);
      await _save(t);
      await t.drag(find.byType(ListView).last, const Offset(0, 3000));
      await t.pumpAndSettle();
      expect(
        find.text('Saved without some images. Retry upload.'),
        findsOneWidget,
      );
      expect(find.text('Retry upload'), findsOneWidget);
      expect(find.text('products list'), findsNothing);
      expect(store.products[id]!.images.length, 2);
      // One saved new image now shows as saved, one still pending.
      expect(find.byTooltip('Remove image'), findsNWidgets(3));

      await t.tap(find.text('Retry upload'));
      await t.pumpAndSettle();
      final retry = repo.inputs.last;
      expect(retry.id, id);
      expect(retry.newImages.map((f) => f.path), ['/tmp/n2.jpg']);
      expect(retry.removedImages, isEmpty);
      final images = store.products[id]!.images;
      expect(images.length, 3);
      expect(images.toSet().length, 3);
      expect(find.text('products list'), findsOneWidget);
    },
  );

  testWidgets('failed removal and 2 new images all stay pending for the retry', (
    t,
  ) async {
    final (store, repo) = await _pump(
      t,
      images: ['products/x/a.jpg', 'products/x/b.jpg', 'products/x/c.jpg'],
      picks: [_f('n1.jpg'), _f('n2.jpg')],
      failRemove: true,
    );
    final id = store.products.values.first.id;
    await t.tap(find.byTooltip('Remove image').last); // c
    await t.pump();
    await _add(t);
    await _add(t);
    await _save(t);
    await t.drag(find.byType(ListView).last, const Offset(0, 3000));
    await t.pumpAndSettle();
    expect(
      find.text('Saved without some images. Retry upload.'),
      findsOneWidget,
    );
    // a, b and the two never-uploaded images; c stays hidden, pending removal.
    expect(find.byTooltip('Remove image'), findsNWidgets(4));

    await t.tap(find.text('Retry upload'));
    await t.pumpAndSettle();
    final retry = repo.inputs.last;
    expect(retry.removedImages, ['products/x/c.jpg']);
    expect(retry.newImages.map((f) => f.path), ['/tmp/n1.jpg', '/tmp/n2.jpg']);
    final images = store.products[id]!.images;
    expect(images, hasLength(4));
    expect(images, isNot(contains('products/x/c.jpg')));
  });

  testWidgets('image controls are disabled while saving', (t) async {
    await _pump(
      t,
      images: ['products/x/a.jpg', 'products/x/b.jpg'],
      latency: const Duration(milliseconds: 300),
    );
    for (var i = 0; i < 4; i++) {
      await t.drag(find.byType(ListView).last, const Offset(0, -3000));
      await t.pumpAndSettle();
    }
    await t.tap(find.widgetWithText(FilledButton, 'Save').last);
    await t.pump(const Duration(milliseconds: 50));
    await t.drag(find.byType(ListView).last, const Offset(0, 3000));
    await t.pump();
    IconButton btn(String tip) => t.widget<IconButton>(
      find
          .ancestor(
            of: find.byTooltip(tip).first,
            matching: find.byType(IconButton),
          )
          .first,
    );
    expect(btn('Remove image').onPressed, isNull);
    expect(btn('Move right').onPressed, isNull);
    expect(tester(t, _addButton).onPressed, isNull);
    await t.pumpAndSettle();
  });

  testWidgets('create then partial failure: Retry upload reuses the new id', (
    t,
  ) async {
    final (store, repo) = await _pump(
      t,
      images: null,
      picks: [_f('n1.jpg'), _f('n2.jpg')],
      failFirst: true,
      uploadBeforeFail: 1,
    );
    final before = store.products.length;
    await _add(t);
    await _add(t);
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'With photos');
    await t.scrollUntilVisible(
      find.text('Pharmacist (required)'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Pharmacist (required)'));
    await t.pumpAndSettle();
    await t.tap(find.text(store.pharmacists.values.first.name).last);
    await t.pumpAndSettle();
    await _save(t);
    expect(repo.inputs.first.id, isNull);
    expect(store.products.length, before + 1);
    final created = store.products.values.firstWhere(
      (p) => p.name == 'With photos',
    );

    await t.drag(find.byType(ListView).last, const Offset(0, 3000));
    await t.pumpAndSettle();
    await t.tap(find.text('Retry upload'));
    await t.pumpAndSettle();
    expect(repo.inputs.last.id, created.id);
    expect(repo.inputs.last.newImages.map((f) => f.path), ['/tmp/n2.jpg']);
    expect(store.products.length, before + 1);
    expect(store.products[created.id]!.images, hasLength(2));
  });

  testWidgets('save without image changes keeps the saved images', (t) async {
    final (store, repo) = await _pump(
      t,
      images: ['products/x/a.jpg', 'products/x/b.jpg'],
    );
    final id = store.products.values.first.id;
    await _save(t);
    final input = repo.inputs.single;
    expect(input.newImages, isEmpty);
    expect(input.removedImages, isEmpty);
    expect(input.imageOrder, ['products/x/a.jpg', 'products/x/b.jpg']);
    expect(store.products[id]!.images, [
      'products/x/a.jpg',
      'products/x/b.jpg',
    ]);
  });

  testWidgets('new product sends picked images with its fields', (t) async {
    final (store, repo) = await _pump(t, images: null, picks: [_f('n.jpg')]);
    await _add(t);
    await t.enterText(find.widgetWithText(TextField, 'Name'), 'With photo');
    await t.scrollUntilVisible(
      find.text('Pharmacist (required)'),
      200,
      scrollable: find
          .descendant(
            of: find.byType(ListView).last,
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Pharmacist (required)'));
    await t.pumpAndSettle();
    await t.tap(find.text(store.pharmacists.values.first.name).last);
    await t.pumpAndSettle();
    await _save(t);
    expect(repo.inputs, hasLength(1));
    final input = repo.inputs.single;
    expect(input.id, isNull);
    expect(input.newImages.map((f) => f.path), ['/tmp/n.jpg']);
    expect(
      store.products.values.firstWhere((p) => p.name == 'With photo').images,
      hasLength(1),
    );
  });

  for (final failReload in [false, true]) {
    testWidgets(
      'partial save without variants reloads them before Retry upload '
      '(reload fails: $failReload)',
      (t) async {
        final (store, repo) = await _pump(
          t,
          images: ['products/x/a.jpg'],
          picks: [_f('n1.jpg'), _f('n2.jpg')],
          hideVariants: true,
          failReload: failReload,
        );
        final id = store.products.values.first.id;
        int count() =>
            store.variants.values.where((v) => v.productId == id).length;
        final before = count();
        await _add(t);
        await _add(t);
        await _save(t);
        await t.drag(find.byType(ListView).last, const Offset(0, 3000));
        await t.pumpAndSettle();
        final retry = find.widgetWithText(TextButton, 'Retry upload');
        if (failReload) {
          expect(
            find.text('Could not reload the saved variants.'),
            findsOneWidget,
          );
          expect(t.widget<TextButton>(retry).onPressed, isNull);
          await t.tap(find.text('Retry reload'));
          await t.pumpAndSettle();
        }
        expect(t.widget<TextButton>(retry).onPressed, isNotNull);
        await t.tap(retry);
        await t.pumpAndSettle();
        final sent = repo.inputs.last.variants;
        expect(sent, isNotEmpty);
        expect(sent.every((v) => v.id != null), isTrue);
        expect(count(), before);
      },
    );
  }
}

TextButton tester(WidgetTester t, Finder f) => t.widget<TextButton>(f);
