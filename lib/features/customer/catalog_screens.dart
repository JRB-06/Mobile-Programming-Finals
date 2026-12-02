import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/common.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_exception.dart';
import '../../core/tier.dart';
import '../../data/providers.dart';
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
    final directory = ref.watch(pharmacistDirectoryProvider(_search.text.trim()));
    return CustomerScaffold(
      title: 'Los Pollos Hermanos',
      index: 0,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Find a pharmacist', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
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
            const Text('Pharmacists', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Expanded(
              child: AsyncState(
                value: directory,
                retry: () => ref.invalidate(pharmacistDirectoryProvider(_search.text.trim())),
                builder: (page) {
                  if (page.items.isEmpty) {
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
                    itemCount: page.items.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) => _PharmacistTile(
                      pharmacist: page.items[i],
                      onTap: () => context.go(
                        '/pharmacist/${page.items[i].id}',
                        extra: page.items[i],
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
                  errorWidget: (_, __, ___) => Container(color: LphColors.placeholder),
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
  ConsumerState<PharmacistProductsScreen> createState() => _PharmacistProductsScreenState();
}

class _PharmacistProductsScreenState extends ConsumerState<PharmacistProductsScreen> {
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
    final pharmacistId = GoRouterState.of(context).pathParameters['pharmacistId'] ?? '';
    final args = ProductArgs(
      pharmacistId: pharmacistId,
      query: _search.text.trim(),
      categoryId: _categoryId,
      tier: _tier,
      sort: _sort,
    );
    final products = ref.watch(productSearchProvider(args));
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
              Text(pharmacist.specialty ?? '', style: const TextStyle(color: LphColors.muted)),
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
                        label: Text(tier.name == 'blueSky' ? 'Blue Sky' : _capitalize(tier.name)),
                        selected: _tier == tier,
                        onSelected: (_) => setState(() => _tier = _tier == tier ? null : tier),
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
                    DropdownMenuItem(value: ProductSort.newest, child: Text('Newest')),
                    DropdownMenuItem(value: ProductSort.priceAsc, child: Text('Price ↑')),
                    DropdownMenuItem(value: ProductSort.priceDesc, child: Text('Price ↓')),
                    DropdownMenuItem(value: ProductSort.rating, child: Text('Rating')),
                  ],
                  onChanged: (value) => setState(() => _sort = value ?? ProductSort.newest),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Expanded(
              child: AsyncState(
                value: products,
                retry: () => ref.invalidate(productSearchProvider(args)),
                builder: (page) {
                  if (page.items.isEmpty) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('No medicines from this pharmacist match "${_search.text}"'),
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
                  return GridView.builder(
                    padding: const EdgeInsets.only(bottom: 16),
                    gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 2,
                      crossAxisSpacing: 12,
                      mainAxisSpacing: 12,
                      childAspectRatio: 0.72,
                    ),
                    itemCount: page.items.length,
                    itemBuilder: (context, i) =>
                        _ProductCard(product: page.items[i], onTap: () => context.go('/product/${page.items[i].id}')),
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
                      errorWidget: (_, __, ___) => Container(color: LphColors.placeholder),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(product.name, maxLines: 2, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(range, style: const TextStyle(color: LphColors.blue, fontSize: 13)),
                  const SizedBox(height: 6),
                  TierBadge(tier: product.bestTier),
                  const SizedBox(height: 4),
                  Text('★ ${product.rating.toStringAsFixed(1)} (${product.reviewCount})',
                      style: const TextStyle(fontSize: 11, color: LphColors.muted)),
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
    final reviews = ref.watch(productReviewsProvider(id));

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
          return SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  height: 220,
                  child: product.imageUrl == null
                      ? Container(
                          color: LphColors.placeholder,
                          child: const Center(child: Icon(Icons.image, size: 48)),
                        )
                      : CachedNetworkImage(
                          imageUrl: product.imageUrl!,
                          fit: BoxFit.cover,
                          errorWidget: (_, __, ___) => Container(color: LphColors.placeholder),
                        ),
                ),
                const SizedBox(height: 12),
                Text(product.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
                const SizedBox(height: 4),
                Text('★ ${product.rating.toStringAsFixed(1)} (${product.reviewCount}) · ${product.categoryName ?? ''}',
                    style: const TextStyle(color: LphColors.muted, fontSize: 13)),
                Text('Handled by ${product.pharmacistName}',
                    style: const TextStyle(color: LphColors.blue, fontSize: 13)),
                const SizedBox(height: 8),
                Text(product.description, style: const TextStyle(color: LphColors.muted)),
                const SizedBox(height: 16),
                const Text('Choose an option', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                ...variants.map(
                  (v) => RadioListTile<String>(
                    value: v.id,
                    groupValue: _variantId,
                    title: Text(v.label),
                    subtitle: Text('${v.price.format()} · ${stockLabel(v.stock)}'),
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
                      onPressed: _qty > 1 ? () => setState(() => _qty--) : null,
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
                  child: Text(selected == null ? 'Select an option' : canAdd ? 'Add to cart' : 'Out of stock'),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Text('Reviews', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                    const Spacer(),
                    TextButton(
                      onPressed: () => context.go('/product/$id/reviews'),
                      child: const Text('See all reviews'),
                    ),
                  ],
                ),
                AsyncState(
                  value: reviews,
                  builder: (page) => Column(
                    children: page.items.take(3).map(_reviewTile).toList(),
                  ),
                ),
              ],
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Added to cart')),
        );
      }
    } on AppException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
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
    final reviews = ref.watch(productReviewsProvider(id));
    return CustomerScaffold(
      title: 'All reviews',
      index: 0,
      showBack: true,
      body: AsyncState(
        value: reviews,
        retry: () => ref.invalidate(productReviewsProvider(id)),
        builder: (page) {
          if (page.items.isEmpty) {
            return const Center(child: Text('No reviews yet'));
          }
          return ListView.separated(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            itemCount: page.items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final review = page.items[i];
              return Card(
                child: ListTile(
                  title: Text(review.reviewerName ?? 'Customer'),
                  subtitle: Text(
                    '${review.variantLabel ?? ''} · ${formatDate(review.createdAt)}',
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
