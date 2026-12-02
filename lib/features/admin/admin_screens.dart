import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../app/common.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_exception.dart';
import '../../core/money.dart';
import '../../core/order_math.dart';
import '../../core/order_status.dart';
import '../../data/providers.dart';
import '../../models/category.dart';
import '../../models/inventory.dart';
import '../../models/order.dart' show OrderDetail;
import '../../models/pharmacist.dart';
import '../../models/product.dart' show Variant;

Future<bool> _confirm(
  BuildContext context,
  String title,
  String body,
  String action,
) async =>
    await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

class AdminScaffold extends StatelessWidget {
  const AdminScaffold({
    super.key,
    required this.title,
    required this.body,
    this.index = 0,
    this.floatingActionButton,
  });

  final String title;
  final Widget body;
  final int index;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: Column(
      children: [
        const OfflineBanner(),
        Expanded(child: body),
      ],
    ),
    floatingActionButton: floatingActionButton,
    bottomNavigationBar: NavigationBar(
      selectedIndex: index,
      onDestinationSelected: (i) => context.go(switch (i) {
        0 => '/admin',
        1 => '/admin/products',
        2 => '/admin/orders',
        _ => '/admin/more',
      }),
      destinations: const [
        NavigationDestination(
          icon: Icon(Icons.dashboard_outlined),
          label: 'Dashboard',
        ),
        NavigationDestination(
          icon: Icon(Icons.inventory_2_outlined),
          label: 'Products',
        ),
        NavigationDestination(
          icon: Icon(Icons.receipt_long_outlined),
          label: 'Orders',
        ),
        NavigationDestination(icon: Icon(Icons.more_horiz), label: 'More'),
      ],
    ),
  );
}

class AdminDashboardScreen extends ConsumerWidget {
  const AdminDashboardScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dashboard = ref.watch(dashboardProvider);
    final lowStock = ref.watch(lowStockProvider);
    return AdminScaffold(
      title: 'Dashboard',
      body: AsyncState(
        value: dashboard,
        retry: () => ref.invalidate(dashboardProvider),
        builder: (data) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Revenue', style: TextStyle(color: LphColors.muted)),
            Text(
              data.revenue.format(),
              style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 4),
            const Text(
              'from delivered orders',
              style: TextStyle(color: LphColors.muted),
            ),
            const SizedBox(height: 16),
            const Text(
              'Orders by status',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: data.ordersByStatus.entries
                  .map(
                    (e) => Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        StatusChip(status: e.key),
                        const SizedBox(width: 4),
                        Text('${e.value}'),
                      ],
                    ),
                  )
                  .toList(),
            ),
            const SizedBox(height: 8),
            Text('Customers ${data.customerCount}'),
            Text('Low stock items ${data.lowStockCount}'),
            const SizedBox(height: 16),
            const Text(
              'Low stock',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            AsyncState(
              value: lowStock,
              retry: () => ref.invalidate(lowStockProvider),
              builder: (list) => list.isEmpty
                  ? const Text(
                      'No low-stock items',
                      style: TextStyle(color: LphColors.muted),
                    )
                  : Column(
                      children: list
                          .map(
                            (item) => ListTile(
                              title: Text(item.productName),
                              subtitle: Text(
                                '${item.variantLabel} · ${item.stock} left',
                              ),
                              onTap: () => context.push(
                                '/admin/products/${item.productId}',
                              ),
                            ),
                          )
                          .toList(),
                    ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.push('/admin/products/new'),
              child: const Text('Add product'),
            ),
            TextButton(
              onPressed: () => context.go('/admin/orders'),
              child: const Text('View orders'),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminProductsScreen extends ConsumerStatefulWidget {
  const AdminProductsScreen({super.key});

  @override
  ConsumerState<AdminProductsScreen> createState() =>
      _AdminProductsScreenState();
}

class _AdminProductsScreenState extends ConsumerState<AdminProductsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final products = ref.watch(adminProductsProvider(_search.text.trim()));
    return AdminScaffold(
      title: 'Products',
      index: 1,
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/admin/products/new'),
        child: const Icon(Icons.add),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          children: [
            TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: 'Search products',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            const Text(
              'Showing archived products too',
              style: TextStyle(fontSize: 11, color: LphColors.muted),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: AsyncState(
                value: products,
                retry: () => ref.invalidate(adminProductsProvider),
                builder: (page) => ListView.separated(
                  itemCount: page.items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final p = page.items[i];
                    final stock = p.variants.fold<int>(
                      0,
                      (n, v) => n + v.stock,
                    );
                    return Card(
                      child: ListTile(
                        title: Text(p.name),
                        subtitle: Text(
                          '${p.variants.length} ${p.variants.length == 1 ? 'variant' : 'variants'} · $stock stock'
                          '${p.archived ? ' · Archived' : ''}',
                        ),
                        onTap: () =>
                            context.push('/admin/products/${p.id}', extra: p),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _VariantForm {
  _VariantForm({
    this.id,
    required this.purity,
    required this.size,
    required this.price,
    required this.stock,
    this.loadedStock,
  });

  String? id;
  final TextEditingController purity;
  final TextEditingController size;
  final TextEditingController price;
  final TextEditingController stock;
  final int? loadedStock;
}

/// Pop when pushed, else go to the list (deep link / context.go leaves nothing to pop).
void _leave(BuildContext context, String listRoute) =>
    context.canPop() ? context.pop() : context.go(listRoute);

/// Picks one gallery image; a test seam so tests need no platform picker.
final productImagePickerProvider = Provider<Future<File?> Function()>(
  (_) => () async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    return x == null ? null : File(x.path);
  },
);

const _maxImages = 5;

class ProductEditorScreen extends ConsumerStatefulWidget {
  const ProductEditorScreen({super.key});

  @override
  ConsumerState<ProductEditorScreen> createState() =>
      _ProductEditorScreenState();
}

class _ProductEditorScreenState extends ConsumerState<ProductEditorScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  String? _pharmacistId;
  String? _categoryId;
  final List<_VariantForm> _variants = [];
  bool _busy = false;
  bool _init = false;
  bool _filled = false;
  bool _archived = false;
  String? _id;
  List<String> _existing = [];
  final List<String> _removed = [];
  List<File> _added = [];
  String? _partialMessage;
  // False while a partial save's variants are not reloaded: Retry would duplicate them.
  bool _variantsSynced = true;
  bool _reloadFailed = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final state = GoRouterState.of(context);
    _id = state.pathParameters['productId'];
    final extra = state.extra;
    if (extra is ManagedProduct) _fill(extra);
  }

  void _fill(ManagedProduct extra) {
    _filled = true;
    _archived = extra.archived;
    _name.text = extra.name;
    _description.text = extra.description;
    _pharmacistId = extra.pharmacistId;
    _categoryId = extra.categoryId;
    _existing = [...extra.images];
    _fillVariants(extra.variants);
  }

  void _replaceVariants(List<Variant> variants) {
    for (final form in _variants) {
      form.purity.dispose();
      form.size.dispose();
      form.price.dispose();
      form.stock.dispose();
    }
    _variants.clear();
    _fillVariants(variants);
  }

  Future<void> _reloadVariants(String id) async {
    setState(() {
      _variantsSynced = false;
      _reloadFailed = false;
    });
    // autoDispose: hold a listener or the read is disposed mid-load.
    final keep = ref.listenManual(managedProductProvider(id), (_, _) {});
    try {
      final fresh = await ref.read(managedProductProvider(id).future);
      if (!mounted) return;
      setState(() {
        if (fresh.variants.isNotEmpty) _replaceVariants(fresh.variants);
        _variantsSynced = true;
      });
    } on AppException {
      if (mounted) setState(() => _reloadFailed = true);
    } finally {
      keep.close();
    }
  }

  void _fillVariants(List<Variant> variants) {
    for (final variant in variants) {
      _variants.add(
        _VariantForm(
          id: variant.id,
          purity: TextEditingController(text: variant.purity.toString()),
          size: TextEditingController(text: variant.sizeLabel),
          price: TextEditingController(
            text: (variant.price.centavos / 100).toStringAsFixed(2),
          ),
          stock: TextEditingController(text: '${variant.stock}'),
          loadedStock: variant.stock,
        ),
      );
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    for (final form in _variants) {
      form.purity.dispose();
      form.size.dispose();
      form.price.dispose();
      form.stock.dispose();
    }
    super.dispose();
  }

  void _invalidateProduct(String? id) {
    ref.invalidate(adminProductsProvider);
    ref.invalidate(lowStockProvider);
    ref.invalidate(dashboardProvider);
    if (id != null) ref.invalidate(managedProductProvider(id));
  }

  Future<void> _setArchived(String id, bool archived) async {
    try {
      await ref.read(inventoryRepositoryProvider).setArchived(id, archived);
      if (!mounted) return;
      _invalidateProduct(id);
      _leave(context, '/admin/products');
    } on AppException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  Future<void> _delete(String id) async {
    if (!await _confirm(
      context,
      'Delete product?',
      'This permanently deletes the product and its variants.',
      'Delete',
    )) {
      return;
    }
    try {
      await ref.read(inventoryRepositoryProvider).deleteProduct(id);
      if (!mounted) return;
      _invalidateProduct(id);
      _leave(context, '/admin/products');
    } on HasOrdersException {
      if (!mounted) return;
      if (await _confirm(
        context,
        'Product has orders',
        'This product has orders, so it cannot be deleted. Archive it instead to hide it from customers.',
        'Archive instead',
      )) {
        await _setArchived(id, true);
      }
    } on AppException catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(e.message)));
    }
  }

  /// Rows are saved: switch to editing that product and keep only the images
  /// that did not upload, so Retry upload never duplicates the ones that did.
  /// [existing], [removed] and [added] are what that save sent, snapshotted
  /// before the await so edits made meanwhile cannot skew the count.
  void _onPartialSave(
    PartialSaveException e,
    List<String> existing,
    List<String> removed,
    List<File> added,
  ) {
    final p = e.product;
    final sent = {...existing, ...removed};
    final uploaded = p.images.where((i) => !sent.contains(i)).length;
    setState(() {
      _id = p.id;
      _filled = true;
      if (p.variants.isNotEmpty) _replaceVariants(p.variants);
      _existing = [
        for (final i in p.images)
          if (!removed.contains(i)) i,
      ];
      // Removals that did not apply stay pending for the retry.
      _removed
        ..clear()
        ..addAll(removed.where(p.images.contains));
      _added = added.skip(uploaded).toList();
      _partialMessage = e.message;
    });
    _invalidateProduct(p.id);
    // An unreadable product comes back without variants: reload before Retry.
    if (p.variants.isEmpty) {
      _reloadVariants(p.id);
    } else {
      _variantsSynced = true;
    }
  }

  Future<void> _addImage() async {
    final file = await ref.read(productImagePickerProvider)();
    if (file == null || !mounted) return;
    if (_existing.length + _added.length >= _maxImages) return;
    setState(() => _added.add(file));
  }

  void _swap<T>(List<T> list, int i, int j) =>
      setState(() => list.setRange(i, j + 1, <T>[list[j], list[i]]));

  Widget _thumb<T>(
    int overall,
    Widget image,
    List<T> group,
    int i,
    VoidCallback onRemove,
  ) {
    Widget btn(IconData icon, String tip, VoidCallback? onTap) => IconButton(
      icon: Icon(icon, size: 18),
      tooltip: tip,
      style: IconButton.styleFrom(
        minimumSize: const Size(28, 28),
        padding: EdgeInsets.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      onPressed: _busy ? null : onTap,
    );
    return SizedBox(
      width: 88,
      child: Column(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(width: 88, height: 88, child: image),
          ),
          Text(overall == 0 ? 'Main' : '${overall + 1}'),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              btn(
                Icons.chevron_left,
                'Move left',
                i == 0 ? null : () => _swap(group, i - 1, i),
              ),
              btn(Icons.close, 'Remove image', onRemove),
              btn(
                Icons.chevron_right,
                'Move right',
                i == group.length - 1 ? null : () => _swap(group, i, i + 1),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _imageSection() {
    final placeholder = Container(color: LphColors.placeholder);
    final toUrl = ref.watch(productImageUrlProvider);
    String? url(String path) {
      final u = toUrl(path);
      return u.startsWith('http') ? u : null;
    }

    final total = _existing.length + _added.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (i, path) in _existing.indexed)
              _thumb(
                i,
                url(path) == null
                    ? placeholder
                    : CachedNetworkImage(
                        imageUrl: url(path)!,
                        fit: BoxFit.cover,
                        errorWidget: (_, __, ___) => placeholder,
                      ),
                _existing,
                i,
                () => setState(() {
                  _existing.remove(path);
                  _removed.add(path);
                }),
              ),
            // shortcut: new images always sit after saved ones; a new image becomes Main only after a second save
            for (final (i, file) in _added.indexed)
              _thumb(
                _existing.length + i,
                Image.file(
                  file,
                  fit: BoxFit.cover,
                  cacheWidth: 200,
                  errorBuilder: (_, __, ___) => placeholder,
                ),
                _added,
                i,
                () => setState(() => _added.removeAt(i)),
              ),
          ],
        ),
        TextButton.icon(
          onPressed: total >= _maxImages || _busy ? null : _addImage,
          icon: const Icon(Icons.add_photo_alternate_outlined),
          label: Text('Add image ($total/$_maxImages)'),
        ),
        if (_partialMessage case final msg?)
          Card(
            color: Theme.of(context).colorScheme.errorContainer,
            child: ListTile(
              title: Text(msg),
              subtitle: _reloadFailed
                  ? const Text('Could not reload the saved variants.')
                  : null,
              trailing: Wrap(
                children: [
                  if (_reloadFailed)
                    TextButton(
                      onPressed: () => _reloadVariants(_id!),
                      child: const Text('Retry reload'),
                    ),
                  TextButton(
                    onPressed: _busy || !_variantsSynced ? null : _save,
                    child: const Text('Retry upload'),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _save() async {
    final pharmacistId = _pharmacistId;
    if (pharmacistId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A pharmacist is required.')),
      );
      return;
    }
    if (_id != null && !_filled) {
      return; // never save blanks over an unloaded record
    }
    setState(() => _busy = true);
    final id = _id;
    final existing = [..._existing];
    final removed = [..._removed];
    final added = [..._added];
    try {
      final variants = _variants
          .where((v) => v.purity.text.trim().isNotEmpty)
          .map(
            (v) => VariantInput(
              id: v.id,
              purity: num.tryParse(v.purity.text.trim()) ?? 0,
              sizeLabel: v.size.text.trim(),
              price: Money(
                ((num.tryParse(v.price.text.trim()) ?? 0) * 100).round(),
              ),
              stock: int.tryParse(v.stock.text.trim()) ?? 0,
              loadedStock: v.id == null ? null : v.loadedStock,
            ),
          )
          .toList();
      await ref
          .read(inventoryRepositoryProvider)
          .saveProduct(
            ProductInput(
              id: id,
              pharmacistId: pharmacistId,
              categoryId: _categoryId,
              name: _name.text.trim(),
              description: _description.text.trim(),
              variants: variants,
              newImages: added,
              removedImages: removed,
              imageOrder: existing,
            ),
          );
      if (mounted) {
        _invalidateProduct(id);
        _leave(context, '/admin/products');
      }
    } on PartialSaveException catch (e) {
      if (mounted) _onPartialSave(e, existing, removed, added);
    } on AppException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = _id;
    if (id != null && !_filled) {
      final loaded = ref.watch(managedProductProvider(id));
      if (loaded.hasValue) {
        _fill(loaded.requireValue);
      } else {
        return AdminScaffold(
          title: 'Product editor',
          index: 1,
          body: AsyncState(
            value: loaded,
            builder: (_) => const SizedBox.shrink(),
            retry: () => ref.invalidate(managedProductProvider(id)),
          ),
        );
      }
    }
    final pharmacists = ref.watch(adminPharmacistsProvider(''));
    final categories = ref.watch(categoriesProvider);
    return AdminScaffold(
      title: id == null ? 'Add product' : 'Product editor',
      index: 1,
      body: MaxWidth(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Images', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            _imageSection(),
            const SizedBox(height: 16),
            const Text(
              'Details',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _description,
              maxLines: 3,
              decoration: const InputDecoration(labelText: 'Description'),
            ),
            const SizedBox(height: 10),
            AsyncState(
              value: categories,
              retry: () => ref.invalidate(categoriesProvider),
              builder: (list) => DropdownButtonFormField<String?>(
                value: _categoryId,
                decoration: const InputDecoration(labelText: 'Category'),
                items: [
                  const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('None'),
                  ),
                  ...list.map(
                    (c) => DropdownMenuItem<String?>(
                      value: c.id,
                      child: Text(c.name),
                    ),
                  ),
                ],
                onChanged: (value) => setState(() => _categoryId = value),
              ),
            ),
            const SizedBox(height: 10),
            AsyncState(
              value: pharmacists,
              retry: () => ref.invalidate(adminPharmacistsProvider),
              builder: (page) => DropdownButtonFormField<String?>(
                // shortcut: only searches the first page of pharmacists; add InventoryRepository.getPharmacist(id) when there are more than 20
                value: page.items.any((p) => p.id == _pharmacistId)
                    ? _pharmacistId
                    : null,
                decoration: const InputDecoration(
                  labelText: 'Pharmacist (required)',
                ),
                items: page.items
                    .map(
                      (p) => DropdownMenuItem<String?>(
                        value: p.id,
                        child: Text(p.name),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _pharmacistId = value),
              ),
            ),
            const SizedBox(height: 16),
            const Text(
              'Variants',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            ..._variants.map(_variantRow),
            TextButton.icon(
              onPressed: () => setState(
                () => _variants.add(
                  _VariantForm(
                    purity: TextEditingController(),
                    size: TextEditingController(),
                    price: TextEditingController(),
                    stock: TextEditingController(text: '0'),
                  ),
                ),
              ),
              icon: const Icon(Icons.add),
              label: const Text('Add variant'),
            ),
            const SizedBox(height: 12),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Saving…' : 'Save'),
            ),
            if (id != null) ...[
              TextButton(
                onPressed: () => _setArchived(id, !_archived),
                child: Text(
                  _archived ? 'Unarchive product' : 'Archive product',
                ),
              ),
              TextButton(
                onPressed: () => _delete(id),
                child: const Text(
                  'Delete product',
                  style: TextStyle(color: LphColors.cancelled),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _variantRow(_VariantForm form) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          children: [
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: form.purity,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Purity %',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: form.size,
                    decoration: const InputDecoration(
                      labelText: 'Size',
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: form.price,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Price',
                      isDense: true,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: form.stock,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Stock',
                      isDense: true,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class AdminOrdersScreen extends ConsumerStatefulWidget {
  const AdminOrdersScreen({super.key});

  @override
  ConsumerState<AdminOrdersScreen> createState() => _AdminOrdersScreenState();
}

class _AdminOrdersScreenState extends ConsumerState<AdminOrdersScreen> {
  OrderStatus? _filter = OrderStatus.paid;

  @override
  Widget build(BuildContext context) {
    final orders = ref.watch(orderListProvider(_filter));
    return AdminScaffold(
      title: 'Orders',
      index: 2,
      body: Column(
        children: [
          SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                FilterChip(
                  label: const Text('All'),
                  selected: _filter == null,
                  onSelected: (_) => setState(() => _filter = null),
                ),
                ...OrderStatus.values.map(
                  (s) => Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: FilterChip(
                      label: Text(_statusName(s)),
                      selected: _filter == s,
                      onSelected: (_) => setState(() => _filter = s),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: AsyncState(
              value: orders,
              retry: () => ref.invalidate(orderListProvider),
              builder: (page) => ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: page.items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final order = page.items[i];
                  return Card(
                    child: ListTile(
                      title: Text('#${order.id.substring(0, 8).toUpperCase()}'),
                      subtitle: Text(
                        '${formatDate(order.createdAt)} · ${order.total.format()}',
                      ),
                      trailing: StatusChip(status: order.status),
                      onTap: () => context.go('/admin/orders/${order.id}'),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A status change moves revenue, the status counts, the list filters and stock.
void _refreshOrders(WidgetRef ref, String orderId) {
  ref.invalidate(_adminOrderDetailProvider(orderId));
  ref.invalidate(orderDetailProvider(orderId));
  ref.invalidate(orderListProvider);
  ref.invalidate(dashboardProvider);
  ref.invalidate(lowStockProvider);
}

String _statusName(OrderStatus status) => switch (status) {
  OrderStatus.paid => 'Paid',
  OrderStatus.packed => 'Packed',
  OrderStatus.shipped => 'Shipped',
  OrderStatus.delivered => 'Delivered',
  OrderStatus.cancelled => 'Cancelled',
};

// Always fetched by id (never the shared cache or the list's extra) so the Customer line shows on first open.
final _adminOrderDetailProvider = FutureProvider.autoDispose
    .family<OrderDetail, String>(
      (ref, id) => ref.watch(orderRepositoryProvider).get(id),
    );

class AdminOrderDetailScreen extends ConsumerWidget {
  const AdminOrderDetailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = GoRouterState.of(context).pathParameters['orderId'] ?? '';
    final detail = ref.watch(_adminOrderDetailProvider(id));
    return AdminScaffold(
      title: 'Order detail',
      index: 2,
      body: AsyncState(
        value: detail,
        retry: () => ref.invalidate(_adminOrderDetailProvider(id)),
        builder: (value) {
          final order = value.order;
          final next = order.status.next;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                'Order #${order.id.substring(0, 8).toUpperCase()}',
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                formatDate(order.createdAt),
                style: const TextStyle(color: LphColors.muted),
              ),
              const SizedBox(height: 12),
              Text('Status: ${_statusName(order.status)}'),
              const SizedBox(height: 8),
              if (value.customer != null)
                Text('${value.customer!.fullName} · ${value.customer!.email}'),
              const SizedBox(height: 12),
              ...value.items.map(
                (item) => ListTile(
                  title: Text(item.productName),
                  subtitle: Text(
                    '${item.pharmacistName} · ${item.variantLabel} × ${item.qty}',
                  ),
                  trailing: Text(item.unitPrice.format()),
                ),
              ),
              PriceSummary(
                quote: OrderQuote(
                  subtotal: order.subtotal,
                  shippingFee: order.shippingFee,
                  total: order.total,
                ),
              ),
              const SizedBox(height: 8),
              if (value.shippingAddress != null)
                Text(
                  'Ship to: ${value.shippingAddress!.label}, ${value.shippingAddress!.city}',
                ),
              if (order.cardLast4 != null)
                Text('Paid with ••••${order.cardLast4}'),
              const SizedBox(height: 16),
              if (next != null)
                FilledButton(
                  onPressed: () async {
                    try {
                      await ref.read(orderRepositoryProvider).advance(order.id);
                      if (!context.mounted) return;
                      _refreshOrders(ref, order.id);
                    } on AppException catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                  },
                  child: Text('Mark as ${_statusName(next).toLowerCase()}'),
                ),
              if (order.status.canAdminCancel)
                TextButton(
                  onPressed: () async {
                    if (!await _confirm(
                      context,
                      'Cancel order?',
                      'The customer will see this order as cancelled.',
                      'Cancel order',
                    )) {
                      return;
                    }
                    try {
                      await ref.read(orderRepositoryProvider).cancel(order.id);
                      if (!context.mounted) return;
                      _refreshOrders(ref, order.id);
                    } on AppException catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                  },
                  child: const Text(
                    'Cancel order',
                    style: TextStyle(color: LphColors.cancelled),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class AdminPharmacistsScreen extends ConsumerStatefulWidget {
  const AdminPharmacistsScreen({super.key});

  @override
  ConsumerState<AdminPharmacistsScreen> createState() =>
      _AdminPharmacistsScreenState();
}

class _AdminPharmacistsScreenState
    extends ConsumerState<AdminPharmacistsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pharmacists = ref.watch(
      adminPharmacistsProvider(_search.text.trim()),
    );
    return AdminScaffold(
      title: 'Pharmacists',
      index: 3,
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/admin/pharmacists/new'),
        child: const Icon(Icons.add),
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          children: [
            TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: 'Search pharmacists',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: AsyncState(
                value: pharmacists,
                retry: () => ref.invalidate(adminPharmacistsProvider),
                builder: (page) => ListView.separated(
                  itemCount: page.items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final p = page.items[i];
                    return Card(
                      child: ListTile(
                        title: Text(p.name),
                        subtitle: Text(
                          '${p.specialty ?? ''}${p.archived ? ' · Archived' : ''}',
                        ),
                        trailing: TextButton(
                          onPressed: () async {
                            try {
                              await ref
                                  .read(inventoryRepositoryProvider)
                                  .setPharmacistArchived(p.id, !p.archived);
                              if (!mounted) return;
                              ref.invalidate(adminPharmacistsProvider);
                            } on AppException catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(e.message)),
                                );
                              }
                            }
                          },
                          child: Text(p.archived ? 'Unarchive' : 'Archive'),
                        ),
                        onTap: () => context.push(
                          '/admin/pharmacists/${p.id}',
                          extra: p,
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class PharmacistEditorScreen extends ConsumerStatefulWidget {
  const PharmacistEditorScreen({super.key});

  @override
  ConsumerState<PharmacistEditorScreen> createState() =>
      _PharmacistEditorScreenState();
}

class _PharmacistEditorScreenState
    extends ConsumerState<PharmacistEditorScreen> {
  final _name = TextEditingController();
  final _photo = TextEditingController();
  final _specialty = TextEditingController();
  bool _busy = false;
  bool _init = false;
  bool _filled = false;
  String? _id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final state = GoRouterState.of(context);
    _id = state.pathParameters['pharmacistId'];
    final extra = state.extra;
    if (extra is Pharmacist) _fill(extra);
  }

  void _fill(Pharmacist extra) {
    _filled = true;
    _name.text = extra.name;
    _photo.text = extra.photoUrl;
    _specialty.text = extra.specialty ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    _photo.dispose();
    _specialty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_id != null && !_filled) return;
    setState(() => _busy = true);
    final id = _id;
    try {
      await ref
          .read(inventoryRepositoryProvider)
          .savePharmacist(
            PharmacistInput(
              id: id,
              name: _name.text.trim(),
              photoUrl: _photo.text.trim(),
              specialty: _specialty.text.trim().isEmpty
                  ? null
                  : _specialty.text.trim(),
            ),
          );
      if (mounted) {
        ref.invalidate(adminPharmacistsProvider);
        _leave(context, '/admin/pharmacists');
      }
    } on AppException catch (e) {
      if (mounted)
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = _id;
    if (id != null && !_filled) {
      // shortcut: only searches the first page of pharmacists; add InventoryRepository.getPharmacist(id) when there are more than 20
      final loaded = ref
          .watch(adminPharmacistsProvider(''))
          .whenData((page) => page.items.where((p) => p.id == id).firstOrNull);
      final found = loaded.value;
      if (found != null) {
        _fill(found);
      } else {
        return AdminScaffold(
          title: 'Pharmacist editor',
          index: 3,
          body: loaded.hasValue
              ? const Center(child: Text('Pharmacist not found.'))
              : AsyncState(
                  value: loaded,
                  builder: (_) => const SizedBox.shrink(),
                  retry: () => ref.invalidate(adminPharmacistsProvider('')),
                ),
        );
      }
    }
    return _form();
  }

  Widget _form() => AdminScaffold(
    title: 'Pharmacist editor',
    index: 3,
    body: MaxWidth(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _photo,
            decoration: const InputDecoration(labelText: 'Photo URL'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _name,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _specialty,
            decoration: const InputDecoration(
              labelText: 'Specialty (optional)',
            ),
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: Text(_busy ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    ),
  );
}

class AdminCategoriesScreen extends ConsumerWidget {
  const AdminCategoriesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final categories = ref.watch(categoriesProvider);
    return AdminScaffold(
      title: 'Categories',
      index: 3,
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.push('/admin/categories/new'),
        child: const Icon(Icons.add),
      ),
      body: AsyncState(
        value: categories,
        retry: () => ref.invalidate(categoriesProvider),
        builder: (list) => ListView.separated(
          padding: const EdgeInsets.all(16),
          itemCount: list.length,
          separatorBuilder: (_, __) => const SizedBox(height: 8),
          itemBuilder: (context, i) {
            final category = list[i];
            return Card(
              child: ListTile(
                title: Text(category.name),
                trailing: IconButton(
                  icon: const Icon(
                    Icons.delete_outline,
                    color: LphColors.cancelled,
                  ),
                  onPressed: () async {
                    if (!await _confirm(
                      context,
                      'Delete category?',
                      'This permanently deletes "${category.name}".',
                      'Delete',
                    )) {
                      return;
                    }
                    try {
                      await ref
                          .read(inventoryRepositoryProvider)
                          .deleteCategory(category.id);
                      if (!context.mounted) return;
                      ref.invalidate(categoriesProvider);
                    } on AppException catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                  },
                ),
                onTap: () => context.push(
                  '/admin/categories/${category.id}',
                  extra: category,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class CategoryEditorScreen extends ConsumerStatefulWidget {
  const CategoryEditorScreen({super.key});

  @override
  ConsumerState<CategoryEditorScreen> createState() =>
      _CategoryEditorScreenState();
}

class _CategoryEditorScreenState extends ConsumerState<CategoryEditorScreen> {
  final _name = TextEditingController();
  final _icon = TextEditingController();
  bool _busy = false;
  bool _init = false;
  bool _filled = false;
  String? _id;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_init) return;
    _init = true;
    final state = GoRouterState.of(context);
    _id = state.pathParameters['categoryId'];
    final extra = state.extra;
    if (extra is Category) _fill(extra);
  }

  void _fill(Category extra) {
    _filled = true;
    _name.text = extra.name;
    _icon.text = extra.icon ?? '';
  }

  @override
  void dispose() {
    _name.dispose();
    _icon.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final id = _id;
    if (id != null && !_filled) {
      final loaded = ref
          .watch(categoriesProvider)
          .whenData((list) => list.where((c) => c.id == id).firstOrNull);
      final found = loaded.value;
      if (found != null) {
        _fill(found);
      } else {
        return AdminScaffold(
          title: 'Category',
          index: 3,
          body: loaded.hasValue
              ? const Center(child: Text('Category not found.'))
              : AsyncState(
                  value: loaded,
                  builder: (_) => const SizedBox.shrink(),
                  retry: () => ref.invalidate(categoriesProvider),
                ),
        );
      }
    }
    return _form();
  }

  Widget _form() => AdminScaffold(
    title: 'Category',
    index: 3,
    body: MaxWidth(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _icon,
              decoration: const InputDecoration(
                labelText: 'Icon (Material icon name)',
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy
                  ? null
                  : () async {
                      setState(() => _busy = true);
                      try {
                        await ref
                            .read(inventoryRepositoryProvider)
                            .saveCategory(
                              CategoryInput(
                                id: _id,
                                name: _name.text.trim(),
                                icon: _icon.text.trim().isEmpty
                                    ? null
                                    : _icon.text.trim(),
                              ),
                            );
                        if (!mounted) return;
                        ref.invalidate(categoriesProvider);
                        _leave(context, '/admin/categories');
                      } on AppException catch (e) {
                        if (mounted) {
                          ScaffoldMessenger.of(context)
                              .showSnackBar(SnackBar(content: Text(e.message)));
                        }
                      } finally {
                        if (mounted) setState(() => _busy = false);
                      }
                    },
              child: Text(_busy ? 'Saving…' : 'Save'),
            ),
          ],
        ),
      ),
    ),
  );
}

class AdminCustomersScreen extends ConsumerStatefulWidget {
  const AdminCustomersScreen({super.key});

  @override
  ConsumerState<AdminCustomersScreen> createState() =>
      _AdminCustomersScreenState();
}

class _AdminCustomersScreenState extends ConsumerState<AdminCustomersScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final customers = ref.watch(adminCustomersProvider(_search.text.trim()));
    return AdminScaffold(
      title: 'Customers',
      index: 3,
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          children: [
            TextField(
              controller: _search,
              decoration: const InputDecoration(
                hintText: 'Search customers',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: AsyncState(
                value: customers,
                retry: () => ref.invalidate(adminCustomersProvider),
                builder: (page) => ListView.separated(
                  itemCount: page.items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final customer = page.items[i];
                    return Card(
                      child: ListTile(
                        title: Text(customer.fullName),
                        subtitle: Text(
                          '${customer.email} · ${customer.orderCount} orders',
                        ),
                        trailing: TextButton(
                          onPressed: () async {
                            final ban = !customer.isBanned;
                            if (!await _confirm(
                              context,
                              ban ? 'Ban customer?' : 'Unban customer?',
                              ban
                                  ? '${customer.fullName} will be able to browse but not buy.'
                                  : '${customer.fullName} will be able to buy again.',
                              ban ? 'Ban' : 'Unban',
                            )) {
                              return;
                            }
                            if (!mounted) return;
                            try {
                              await ref
                                  .read(adminRepositoryProvider)
                                  .setBanned(customer.id, ban);
                              if (!mounted) return;
                              ref.invalidate(adminCustomersProvider);
                            } on AppException catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text(e.message)),
                                );
                              }
                            }
                          },
                          child: Text(customer.isBanned ? 'Unban' : 'Ban'),
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class AdminSettingsScreen extends ConsumerStatefulWidget {
  const AdminSettingsScreen({super.key});

  @override
  ConsumerState<AdminSettingsScreen> createState() =>
      _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends ConsumerState<AdminSettingsScreen> {
  final _fee = TextEditingController();
  bool _ready = false;
  String? _feeError;

  @override
  void dispose() {
    _fee.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fee = ref.watch(shippingFeeProvider);
    final loaded = fee.value;
    if (!_ready && loaded != null) {
      _fee.text = (loaded.centavos / 100).toStringAsFixed(2);
      _ready = true;
    }
    return AdminScaffold(
      title: 'Settings',
      index: 3,
      body: AsyncState(
        value: fee,
        retry: () => ref.invalidate(shippingFeeProvider),
        builder: (_) => MaxWidth(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _fee,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'Shipping fee per order',
                    hintText: '₱50.00',
                    errorText: _feeError,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Applies to new orders only',
                  style: TextStyle(fontSize: 11, color: LphColors.muted),
                ),
                const SizedBox(height: 20),
                FilledButton(
                  onPressed: () async {
                    final Money amount;
                    try {
                      amount = Money.parse(_fee.text.trim());
                    } on FormatException {
                      setState(() => _feeError = 'Enter an amount like 50.00');
                      return;
                    }
                    setState(() => _feeError = null);
                    try {
                      await ref
                          .read(adminRepositoryProvider)
                          .setShippingFee(amount);
                      ref.invalidate(shippingFeeProvider);
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('Shipping fee saved')),
                        );
                      }
                    } on AppException catch (e) {
                      if (mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                  },
                  child: const Text('Save'),
                ),
                const SizedBox(height: 20),
                TextButton(
                  onPressed: () async {
                    await ref.read(authRepositoryProvider).signOut();
                    if (mounted) context.go('/auth/login');
                  },
                  child: const Text(
                    'Log out',
                    style: TextStyle(color: LphColors.cancelled),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class AdminMoreScreen extends ConsumerWidget {
  const AdminMoreScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => AdminScaffold(
    title: 'More',
    index: 3,
    body: ListView(
      children: [
        ListTile(
          title: const Text('Pharmacists'),
          onTap: () => context.go('/admin/pharmacists'),
        ),
        ListTile(
          title: const Text('Categories'),
          onTap: () => context.go('/admin/categories'),
        ),
        ListTile(
          title: const Text('Customers'),
          onTap: () => context.go('/admin/customers'),
        ),
        ListTile(
          title: const Text('Settings'),
          onTap: () => context.go('/admin/settings'),
        ),
        ListTile(
          leading: const Icon(Icons.logout, color: LphColors.cancelled),
          title: const Text('Log out'),
          onTap: () async {
            try {
              await ref.read(authRepositoryProvider).signOut();
              if (context.mounted) context.go('/auth/login');
            } on AppException catch (e) {
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(SnackBar(content: Text(e.message)));
              }
            }
          },
        ),
      ],
    ),
  );
}
