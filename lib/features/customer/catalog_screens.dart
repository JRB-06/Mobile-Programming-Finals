import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart' hide Page;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/common.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_exception.dart';
import '../../core/tier.dart';
import '../../data/providers.dart';
import '../../models/page.dart';
import '../../models/pharmacist.dart';
import '../../models/product.dart';
import '../../models/review.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return CustomerScaffold(
      title: 'Los Pollos Hermanos',
      index: 0,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Find a pharmacist',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: 'Search pharmacists by name or specialty',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 16),
            const Text(
              'Pharmacists',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _Paged<Pharmacist>(
                key: ValueKey(_search.text.trim()),
                provider: (p) => pharmacistPageProvider((
                  query: _search.text.trim(),
                  page: p,
                )),
                builder: (items) {
                  if (items.isEmpty) {
                    return Column(
                      children: [
                        Text('No pharmacists match "${_search.text}"'),
                        TextButton(
                          onPressed: () {
                            _search.clear();
                            setState(() {});
                          },
                          child: const Text('Clear search'),
                        ),
                      ],
                    );
                  }
                  return ListView.separated(
                    itemCount: items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) => _PharmacistTile(
                      pharmacist: items[i],
                      onTap: () => context.go(
                        '/pharmacist/${items[i].id}',
                        extra: items[i],
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PharmacistTile extends StatelessWidget {
  const _PharmacistTile({required this.pharmacist, required this.onTap});

  final Pharmacist pharmacist;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: pharmacist.photoUrl.isEmpty
              ? Container(width: 56, height: 56, color: LphColors.placeholder)
              : CachedNetworkImage(
                  imageUrl: pharmacist.photoUrl,
                  width: 56,
                  height: 56,
                  fit: BoxFit.cover,
                  errorWidget: (_, __, ___) =>
                      Container(color: LphColors.placeholder),
                ),
        ),
        title: Text(pharmacist.name),
        subtitle: Text(pharmacist.specialty ?? ''),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}

class PharmacistProductsScreen extends ConsumerStatefulWidget {
  const PharmacistProductsScreen({super.key});

  @override
  ConsumerState<PharmacistProductsScreen> createState() =>
      _PharmacistProductsScreenState();
}

class _PharmacistProductsScreenState
    extends ConsumerState<PharmacistProductsScreen> {
  final _search = TextEditingController();
  String? _categoryId;
  Tier? _tier;
  ProductSort _sort = ProductSort.newest;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pharmacistId =
        GoRouterState.of(context).pathParameters['pharmacistId'] ?? '';
    final args = ProductArgs(
      pharmacistId: pharmacistId,
      query: _search.text.trim(),
      categoryId: _categoryId,
      tier: _tier,
      sort: _sort,
    );
    final categories = ref.watch(categoriesProvider);
    final extra = GoRouterState.of(context).extra;
    final pharmacist = extra is Pharmacist ? extra : null;

    return CustomerScaffold(
      title: pharmacist?.name ?? 'Pharmacist products',
      index: 0,
      showBack: true,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (pharmacist != null)
              Text(
                pharmacist.specialty ?? '',
                style: const TextStyle(color: LphColors.muted),
              ),
            TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: 'Search medicines',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            AsyncState(
              value: categories,
              retry: () => ref.invalidate(categoriesProvider),
              builder: (list) => SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    FilterChip(
                      label: const Text('All'),
                      selected: _categoryId == null,
                      onSelected: (_) => setState(() => _categoryId = null),
                    ),
                    ...list.map(
                      (c) => FilterChip(
                        label: Text(c.name),
                        selected: _categoryId == c.id,
                        onSelected: (_) => setState(() => _categoryId = c.id),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final tier in Tier.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: FilterChip(
                        label: Text(
                          tier.name == 'blueSky'
                              ? 'Blue Sky'
                              : _capitalize(tier.name),
                        ),
                        selected: _tier == tier,
                        onSelected: (_) =>
                            setState(() => _tier = _tier == tier ? null : tier),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Text('Sort:', style: TextStyle(color: LphColors.muted)),
                const SizedBox(width: 8),
                DropdownButton<ProductSort>(
                  value: _sort,
                  items: const [
                    DropdownMenuItem(
                      value: ProductSort.newest,
                      child: Text('Newest'),
                    ),
                    DropdownMenuItem(
                      value: ProductSort.priceAsc,
                      child: Text('Price ↑'),
                    ),
                    DropdownMenuItem(
                      value: ProductSort.priceDesc,
                      child: Text('Price ↓'),
                    ),
                    DropdownMenuItem(
                      value: ProductSort.rating,
                      child: Text('Rating'),
                    ),
                  ],
                  onChanged: (value) =>
                      setState(() => _sort = value ?? ProductSort.newest),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _Paged<ProductCard>(
                key: ValueKey(args),
                provider: (p) =>
                    productSearchPageProvider((args: args, page: p)),
                builder: (items) {
                  if (items.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _search.text.isEmpty && _categoryId == null && _tier == null
                                ? 'This pharmacist has no medicines yet.'
                                : 'No medicines from this pharmacist match "${_search.text}"',
                          ),
                          TextButton(
                            onPressed: () => setState(() {
                              _search.clear();
                              _categoryId = null;
                              _tier = null;
                            }),
                            child: const Text('Clear filters'),
                          ),
                        ],
                      ),
                    );
                  }
                  // Screen width, not the padded box: 600dp must give 3 columns.
                  final width = MediaQuery.sizeOf(context).width;
                  return GridView.builder(
                    padding: const EdgeInsets.only(bottom: 16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: width >= 900
                          ? 4
                          : width >= 600
                          ? 3
                          : 2,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: 0.72,
                    ),
                    itemCount: items.length,
                    itemBuilder: (context, i) => _ProductCard(
                      product: items[i],
                      onTap: () => context.go('/product/${items[i].id}'),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _capitalize(String value) =>
    value.isEmpty ? value : value[0].toUpperCase() + value.substring(1);

class _ProductCard extends StatelessWidget {
  const _ProductCard({required this.product, required this.onTap});

  final ProductCard product;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final range = product.minPrice == product.maxPrice
        ? product.minPrice.format()
        : '${product.minPrice.format()} – ${product.maxPrice.format()}';
    return InkWell(
      onTap: onTap,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              height: 110,
              width: double.infinity,
              child: product.imageUrl == null
                  ? Container(color: LphColors.placeholder)
                  : CachedNetworkImage(
                      imageUrl: product.imageUrl!,
                      fit: BoxFit.cover,
                      errorWidget: (_, __, ___) =>
                          Container(color: LphColors.placeholder),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    product.name,
                    maxLines: 2,
                    style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    range,
                    style: const TextStyle(color: LphColors.blue, fontSize: 13),
                  ),
                  const SizedBox(height: 6),
                  TierBadge(tier: product.bestTier),
                  const SizedBox(height: 4),
                  Text(
                    '★ ${product.rating.toStringAsFixed(1)} (${product.reviewCount})',
                    style: const TextStyle(
                      fontSize: 11,
                      color: LphColors.muted,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ProductScreen extends ConsumerStatefulWidget {
  const ProductScreen({super.key});

  @override
  ConsumerState<ProductScreen> createState() => _ProductScreenState();
}

class _ProductScreenState extends ConsumerState<ProductScreen> {
  String? _variantId;
  int _qty = 1;
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final id = GoRouterState.of(context).pathParameters['productId'] ?? '';
    final detail = ref.watch(productDetailProvider(id));
    final reviews = ref.watch(productReviewsPageProvider((id: id, page: 0)));

    return CustomerScaffold(
      title: 'Product',
      index: 0,
      showBack: true,
      body: AsyncState(
        value: detail,
        retry: () => ref.invalidate(productDetailProvider(id)),
        builder: (product) {
          final variants = product.variants.where((v) => !v.archived).toList();
          final matches = variants.where((v) => v.id == _variantId).toList();
          final selected = matches.isEmpty ? null : matches.first;
          final canAdd = selected != null && selected.stock > 0;
          final images = product.images.isNotEmpty
              ? product.images
              : [if (product.imageUrl != null) product.imageUrl!];
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: MaxWidth(
              maxWidth: 720,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    height: 220,
                    child: images.isEmpty
                        ? Container(
                            color: LphColors.placeholder,
                            child: const Center(
                              child: Icon(Icons.image, size: 48),
                            ),
                          )
                        : PageView(
                            children: [
                              for (final url in images)
                                CachedNetworkImage(
                                  imageUrl: url,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, __, ___) =>
                                      Container(color: LphColors.placeholder),
                                ),
                            ],
                          ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    product.name,
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '★ ${product.rating.toStringAsFixed(1)} (${product.reviewCount}) · ${product.categoryName ?? ''}',
                    style: const TextStyle(
                      color: LphColors.muted,
                      fontSize: 13,
                    ),
                  ),
                  Row(
                    children: [
                      ClipOval(
                        child: product.pharmacistPhotoUrl.isEmpty
                            ? Container(
                                width: 28,
                                height: 28,
                                color: LphColors.placeholder,
                              )
                            : CachedNetworkImage(
                                imageUrl: product.pharmacistPhotoUrl,
                                width: 28,
                                height: 28,
                                fit: BoxFit.cover,
                                errorWidget: (_, __, ___) =>
                                    Container(color: LphColors.placeholder),
                              ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Handled by ${product.pharmacistName}',
                        style: const TextStyle(
                          color: LphColors.blue,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    product.description,
                    style: const TextStyle(color: LphColors.muted),
                  ),
                  const SizedBox(height: 16),
                  const Text(
                    'Choose an option',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  ...variants.map(
                    (v) => RadioListTile<String>(
                      value: v.id,
                      groupValue: _variantId,
                      title: Text(v.label),
                      subtitle: Text(
                        '${v.price.format()} · ${stockLabel(v.stock)}',
                      ),
                      secondary: TierBadge(tier: v.tier),
                      onChanged: v.stock <= 0
                          ? null
                          : (value) => setState(() {
                              _variantId = value;
                              _qty = 1;
                            }),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      const Text('Quantity'),
                      const Spacer(),
                      IconButton(
                        onPressed: _qty > 1
                            ? () => setState(() => _qty--)
                            : null,
                        icon: const Icon(Icons.remove_circle_outline),
                      ),
                      Text('$_qty'),
                      IconButton(
                        onPressed: selected != null && _qty < selected.stock
                            ? () => setState(() => _qty++)
                            : null,
                        icon: const Icon(Icons.add_circle_outline),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy || !canAdd ? null : () => _addToCart(),
                    child: Text(
                      selected == null
                          ? 'Select an option'
                          : canAdd
                          ? 'Add to cart'
                          : 'Out of stock',
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: [
                      const Text(
                        'Reviews',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => context.go('/product/$id/reviews'),
                        child: const Text('See all reviews'),
                      ),
                    ],
                  ),
                  AsyncState(
                    value: reviews,
                    retry: () => ref.invalidate(
                      productReviewsPageProvider((id: id, page: 0)),
                    ),
                    builder: (page) => page.items.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.all(8),
                            child: Text('No reviews yet'),
                          )
                        : Column(
                            children: page.items
                                .take(3)
                                .map(_reviewTile)
                                .toList(),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _reviewTile(Review review) => Card(
    child: ListTile(
      title: Text(review.reviewerName ?? 'Customer'),
      subtitle: Text(review.comment ?? ''),
      trailing: Text('★ ${review.rating}'),
    ),
  );

  Future<void> _addToCart() async {
    final variantId = _variantId;
    if (variantId == null) return;
    setState(() => _busy = true);
    try {
      await ref.read(cartRepositoryProvider).add(variantId, qty: _qty);
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(const SnackBar(content: Text('Added to cart')));
      }
    } on AppException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class AllReviewsScreen extends ConsumerWidget {
  const AllReviewsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = GoRouterState.of(context).pathParameters['productId'] ?? '';
    return CustomerScaffold(
      title: 'All reviews',
      index: 0,
      showBack: true,
      body: _Paged<Review>(
        provider: (p) => productReviewsPageProvider((id: id, page: p)),
        builder: (items) {
          if (items.isEmpty) {
            return const Center(child: Text('No reviews yet'));
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final review = items[i];
              return Card(
                child: ListTile(
                  title: Text(review.reviewerName ?? 'Customer'),
                  subtitle: Text(
                    [
                      if ((review.comment ?? '').isNotEmpty) review.comment!,
                      '${review.variantLabel ?? ''} · ${formatDate(review.createdAt)}',
                    ].join('\n'),
                  ),
                  trailing: Text('★ ${review.rating}'),
                ),
              );
            },
          );
        },
      ),
    );
  }
}

/// Loads page 0, then the next page on scroll near the end or on "Load more".
/// Give it a new key to reset to page 0 when filters change.
class _Paged<T> extends ConsumerStatefulWidget {
  const _Paged({super.key, required this.provider, required this.builder});

  final FutureProvider<Page<T>> Function(int page) provider;
  final Widget Function(List<T> items) builder;

  @override
  ConsumerState<_Paged<T>> createState() => _PagedState<T>();
}

class _PagedState<T> extends ConsumerState<_Paged<T>> {
  int _pages = 1;
  bool _canMore = false;

  void _more() {
    _canMore = false;
    // Scroll notifications can fire during layout, so defer the rebuild.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _pages++);
    });
  }

  @override
  Widget build(BuildContext context) {
    final values = [
      for (var i = 0; i < _pages; i++) ref.watch(widget.provider(i)),
    ];
    if (!values.first.hasValue) {
      return AsyncState(
        value: values.first,
        retry: () {
          // Refetch every loaded page together so a fresh page 0 never sits beside stale later pages.
          for (var i = 0; i < _pages; i++) {
            ref.invalidate(widget.provider(i));
          }
          setState(() => _pages = 1);
        },
        builder: (_) => const SizedBox.shrink(),
      );
    }
    final last = values.last;
    _canMore = last.hasValue && !last.isLoading && last.requireValue.hasMore;
    final Widget footer;
    if (last.hasError) {
      footer = TextButton(
        onPressed: () => ref.invalidate(widget.provider(_pages - 1)),
        child: const Text('Retry loading more'),
      );
    } else if (!last.hasValue) {
      footer = const Padding(
        padding: EdgeInsets.all(8),
        child: Center(child: CircularProgressIndicator()),
      );
    } else if (_canMore) {
      footer = TextButton(onPressed: _more, child: const Text('Load more'));
    } else {
      footer = const SizedBox.shrink();
    }
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (_canMore && n.metrics.extentAfter < 200) _more();
        return false;
      },
      child: Column(
        children: [
          Expanded(
            child: widget.builder([for (final v in values) ...?v.value?.items]),
          ),
          footer,
        ],
      ),
    );
  }
}
