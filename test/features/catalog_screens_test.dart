import 'package:flutter/material.dart' hide Page;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/core/tier.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/data/repositories.dart';
import 'package:los_pollos_hermanos/features/customer/catalog_screens.dart';
import 'package:los_pollos_hermanos/models/category.dart';
import 'package:los_pollos_hermanos/models/page.dart';
import 'package:los_pollos_hermanos/models/pharmacist.dart';
import 'package:los_pollos_hermanos/models/product.dart';
import 'package:los_pollos_hermanos/models/review.dart';
import 'package:los_pollos_hermanos/app/providers.dart';

/// 45 rows of everything, served 20 at a time; records the page numbers asked for.
class _Repo implements CatalogRepository {
  _Repo({this.detail, this.reviewCount = 45, this.failures = 0, this.productTotal = 45});
  final int productTotal;
  final ProductDetail? detail;
  final int reviewCount;
  int failures; // the next N pharmacists/getProduct calls throw
  final productCalls = <({String? categoryId, int page})>[];
  final pharmacistPages = <int>[];
  final productPages = <int>[];
  final reviewPages = <int>[];

  Page<T> _page<T>(int total, int page, T Function(int) make) {
    final from = page * pageSize;
    final to = (from + pageSize).clamp(0, total);
    return Page(
      items: [for (var i = from; i < to; i++) make(i)],
      page: page,
      hasMore: to < total,
    );
  }

  @override
  Future<Page<Pharmacist>> pharmacists({
    String query = '',
    int page = 0,
  }) async {
    pharmacistPages.add(page);
    if (failures-- > 0) throw Exception('boom');
    return _page(
      45,
      page,
      (i) => Pharmacist(id: 'ph$i', name: 'Pharmacist $i', photoUrl: ''),
    );
  }

  @override
  Future<Page<ProductCard>> searchProducts({
    String query = '',
    ProductFilter filter = const ProductFilter(),
    int page = 0,
  }) async {
    productPages.add(page);
    productCalls.add((categoryId: filter.categoryId, page: page));
    return _page(
      productTotal,
      page,
      (i) => ProductCard(
        id: 'p$i',
        name: 'Product $i',
        pharmacistId: 'ph1',
        pharmacistName: 'Ph',
        minPrice: Money(100),
        maxPrice: Money(100),
        bestTier: Tier.pharma,
        inStock: true,
      ),
    );
  }

  @override
  Future<ProductDetail> getProduct(String productId) async {
    if (failures-- > 0) throw Exception('boom');
    return detail!;
  }

  @override
  Future<Page<Review>> productReviews(String productId, {int page = 0}) async {
    reviewPages.add(page);
    return _page(
      reviewCount,
      page,
      (i) => Review(
        id: 'r$i',
        productId: productId,
        rating: 5,
        comment: 'Comment $i',
        createdAt: DateTime(2026, 1, 1),
      ),
    );
  }

  @override
  Future<List<Category>> categories() async => const [
    Category(id: 'c1', name: 'Cold'),
  ];
}

Future<void> _pump(
  WidgetTester tester,
  _Repo repo,
  String location, {
  Size size = const Size(400, 800),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(path: '/home', builder: (_, _) => const HomeScreen()),
      GoRoute(
        path: '/pharmacist/:pharmacistId',
        builder: (_, _) => const PharmacistProductsScreen(),
      ),
      GoRoute(
        path: '/product/:productId',
        builder: (_, _) => const ProductScreen(),
      ),
      GoRoute(
        path: '/product/:productId/reviews',
        builder: (_, _) => const AllReviewsScreen(),
      ),
    ],
  );
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) =>
          null, // Riverpod's default auto-retry would hide the error state
      overrides: [
        catalogRepositoryProvider.overrideWithValue(repo),
        cartProvider.overrideWith((_) => const Stream.empty()),
        connectivityProvider.overrideWith((_) => Stream.value(true)),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await tester.pumpAndSettle();
}

ProductDetail _detail({
  List<String> images = const [],
  String? imageUrl,
  List<Variant> variants = const [],
}) => ProductDetail(
  variants: variants,
  id: 'p1',
  name: 'Aspirin',
  imageUrl: imageUrl,
  pharmacistId: 'ph1',
  pharmacistName: 'Walter',
  minPrice: Money(100),
  maxPrice: Money(100),
  bestTier: Tier.pharma,
  inStock: true,
  pharmacistPhotoUrl: 'https://example.invalid/walter.png',
  images: images,
);

void main() {
  testWidgets('pharmacist directory loads the next page on Load more', (
    tester,
  ) async {
    final repo = _Repo();
    await _pump(tester, repo, '/home');
    expect(repo.pharmacistPages, [0]);
    await tester.dragUntilVisible(
      find.text('Load more'),
      find.byType(ListView),
      const Offset(0, -300),
    );
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(repo.pharmacistPages, [0, 1]);
  });

  testWidgets('directory loads the next page on scroll near the end', (
    tester,
  ) async {
    final repo = _Repo();
    await _pump(tester, repo, '/home');
    await tester.fling(find.byType(ListView), const Offset(0, -5000), 5000);
    await tester.pumpAndSettle();
    expect(repo.pharmacistPages, contains(1));
  });

  testWidgets('searching resets to page 0', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, '/home');
    await tester.fling(find.byType(ListView), const Offset(0, -5000), 5000);
    await tester.pumpAndSettle();
    repo.pharmacistPages.clear();
    await tester.enterText(find.byType(TextField), 'abc');
    await tester.pumpAndSettle();
    expect(repo.pharmacistPages, [0]);
  });

  testWidgets('products list pages and grid columns adapt to width', (
    tester,
  ) async {
    final repo = _Repo();
    for (final (width, cols) in [(400.0, 2), (700.0, 3), (1000.0, 4)]) {
      await _pump(tester, repo, '/pharmacist/ph1', size: Size(width, 900));
      final grid = tester.widget<GridView>(find.byType(GridView));
      final d = grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
      expect(d.crossAxisCount, cols, reason: 'width $width');
    }
    await _pump(tester, repo, '/pharmacist/ph1');
    await tester.fling(find.byType(GridView), const Offset(0, -9000), 9000);
    await tester.pumpAndSettle();
    expect(repo.productPages, contains(1));
  });

  testWidgets('all reviews shows comments and loads more', (tester) async {
    final repo = _Repo();
    await _pump(tester, repo, '/product/p1/reviews');
    expect(find.textContaining('Comment 0'), findsOneWidget);
    await tester.fling(find.byType(ListView), const Offset(0, -9000), 9000);
    await tester.pumpAndSettle();
    expect(repo.reviewPages, contains(1));
  });

  testWidgets('product detail: gallery, pharmacist photo, MaxWidth', (
    tester,
  ) async {
    final repo = _Repo(
      detail: _detail(
        images: [
          'https://example.invalid/a.png',
          'https://example.invalid/b.png',
        ],
      ),
    );
    await _pump(tester, repo, '/product/p1', size: const Size(1000, 900));
    expect(find.byType(PageView), findsOneWidget);
    expect(
      tester
          .widget<PageView>(find.byType(PageView))
          .childrenDelegate
          .estimatedChildCount,
      2,
    );
    expect(find.text('Handled by Walter'), findsOneWidget);
    expect(tester.getSize(find.text('Handled by Walter')).width, lessThan(720));
    final column = tester.getSize(find.byType(PageView)).width;
    expect(column, lessThanOrEqualTo(720));
  });

  testWidgets('product detail falls back to imageUrl; empty reviews say so', (
    tester,
  ) async {
    final repo = _Repo(
      detail: _detail(imageUrl: 'https://example.invalid/c.png'),
      reviewCount: 0,
    );
    await _pump(tester, repo, '/product/p1');
    expect(
      tester
          .widget<PageView>(find.byType(PageView))
          .childrenDelegate
          .estimatedChildCount,
      1,
    );
    await tester.dragUntilVisible(
      find.text('No reviews yet'),
      find.byType(SingleChildScrollView),
      const Offset(0, -200),
    );
    expect(find.text('No reviews yet'), findsOneWidget);
  });
  testWidgets('grid breakpoints at 599, 600, 899 and 900', (tester) async {
    for (final (width, cols) in [
      (599.0, 2),
      (600.0, 3),
      (899.0, 3),
      (900.0, 4),
    ]) {
      await _pump(tester, _Repo(), '/pharmacist/ph1', size: Size(width, 900));
      final d =
          tester.widget<GridView>(find.byType(GridView)).gridDelegate
              as SliverGridDelegateWithFixedCrossAxisCount;
      expect(d.crossAxisCount, cols, reason: 'width $width');
    }
  });

  testWidgets('scrolling loads exactly pages 0, 1, 2 with no duplicates', (
    tester,
  ) async {
    final repo = _Repo();
    await _pump(
      tester,
      repo,
      '/product/p1/reviews',
      size: const Size(400, 8000),
    );
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Load more'));
    await tester.pumpAndSettle();
    expect(repo.reviewPages, [0, 1, 2]);
    expect(find.text('Load more'), findsNothing);
    expect(find.byType(ListTile), findsNWidgets(45));
    for (final i in [0, 19, 20, 44]) {
      expect(find.textContaining('Comment $i\n'), findsOneWidget);
    }
  });

  testWidgets('flinging the directory requests pages in order, once each', (
    tester,
  ) async {
    final repo = _Repo();
    await _pump(tester, repo, '/home');
    for (var i = 0; i < 4; i++) {
      await tester.fling(find.byType(ListView), const Offset(0, -9000), 9000);
      await tester.pumpAndSettle();
    }
    expect(repo.pharmacistPages, [0, 1, 2]);
  });

  testWidgets('changing the category resets the product list to page 0', (
    tester,
  ) async {
    final repo = _Repo();
    await _pump(tester, repo, '/pharmacist/ph1');
    await tester.fling(find.byType(GridView), const Offset(0, -9000), 9000);
    await tester.pumpAndSettle();
    expect(repo.productPages, contains(1));
    repo.productCalls.clear();
    await tester.tap(find.widgetWithText(FilterChip, 'Cold'));
    await tester.pumpAndSettle();
    expect(repo.productCalls, [(categoryId: 'c1', page: 0)]);
  });

  testWidgets('a failed load shows Retry and recovers', (tester) async {
    final repo = _Repo(detail: _detail(), failures: 1);
    await _pump(tester, repo, '/product/p1');
    expect(find.text('Retry'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsNothing);
    expect(find.text('Aspirin'), findsOneWidget);
  });

  testWidgets('a failed directory load retries from page 0', (tester) async {
    final repo = _Repo(failures: 1);
    await _pump(tester, repo, '/home');
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(repo.pharmacistPages, [0, 0]);
    expect(find.text('Pharmacist 0'), findsOneWidget);
  });

  testWidgets('an out-of-stock variant cannot be selected or added', (
    tester,
  ) async {
    final repo = _Repo(
      detail: _detail(
        variants: [
          Variant(
            id: 'v1',
            productId: 'p1',
            purity: 99,
            sizeLabel: '10ml',
            price: Money(100),
            stock: 0,
          ),
        ],
      ),
    );
    await _pump(tester, repo, '/product/p1');
    await tester.tap(find.byType(RadioListTile<String>), warnIfMissed: false);
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(find.byType(FilledButton));
    expect(button.onPressed, isNull);
    expect(find.text('Select an option'), findsOneWidget);
  });

  testWidgets('empty pharmacist with no query says it has no medicines', (tester) async {
    await _pump(tester, _Repo(productTotal: 0), '/pharmacist/ph1');
    expect(find.text('This pharmacist has no medicines yet.'), findsOneWidget);
  });

  testWidgets('empty result with a query keeps the match text', (tester) async {
    await _pump(tester, _Repo(productTotal: 0), '/pharmacist/ph1');
    await tester.enterText(find.byType(TextField).first, 'zzz');
    await tester.pumpAndSettle(const Duration(seconds: 1));
    expect(find.text('No medicines from this pharmacist match "zzz"'), findsOneWidget);
  });
}
