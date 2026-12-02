import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/common.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_exception.dart';
import '../../core/money.dart';
import '../../core/order_math.dart';
import '../../core/order_status.dart';
import '../../core/tier.dart';
import '../../data/providers.dart';
import '../../models/category.dart';
import '../../models/inventory.dart';
import '../../models/pharmacist.dart';
import '../../models/product.dart';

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
        body: body,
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
            NavigationDestination(icon: Icon(Icons.dashboard_outlined), label: 'Dashboard'),
            NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'Products'),
            NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'Orders'),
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
        builder: (data) => ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text('Revenue', style: TextStyle(color: LphColors.muted)),
            Text(data.revenue.format(),
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            const Text('from delivered orders', style: TextStyle(color: LphColors.muted)),
            const SizedBox(height: 16),
            const Text('Orders by status', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: data.ordersByStatus.entries
                  .map((e) => StatusChip(status: e.key))
                  .toList(),
            ),
            const SizedBox(height: 8),
            Text('Customers ${data.customerCount}'),
            const SizedBox(height: 16),
            const Text('Low stock', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            AsyncState(
              value: lowStock,
              builder: (list) => Column(
                children: list
                    .map(
                      (item) => ListTile(
                        title: Text(item.productName),
                        subtitle: Text('${item.variantLabel} · ${item.stock} left'),
                        onTap: () => context.go('/admin/products/${item.productId}'),
                      ),
                    )
                    .toList(),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: () => context.go('/admin/products/new'),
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
  ConsumerState<AdminProductsScreen> createState() => _AdminProductsScreenState();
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
        onPressed: () => context.go('/admin/products/new'),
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
            const Text('Showing archived products too',
                style: TextStyle(fontSize: 11, color: LphColors.muted)),
            const SizedBox(height: 8),
            Expanded(
              child: AsyncState(
                value: products,
                builder: (page) => ListView.separated(
                  itemCount: page.items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final p = page.items[i];
                    final stock = p.variants.fold<int>(0, (n, v) => n + v.stock);
                    return Card(
                      child: ListTile(
                        title: Text(p.name),
                        subtitle: Text(
                          '${p.variants.length} ${p.variants.length == 1 ? 'variant' : 'variants'} · $stock stock'
                          '${p.archived ? ' · Archived' : ''}',
                        ),
                        onTap: () => context.go('/admin/products/${p.id}', extra: p),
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

class ProductEditorScreen extends ConsumerStatefulWidget {
  const ProductEditorScreen({super.key});

  @override
  ConsumerState<ProductEditorScreen> createState() => _ProductEditorScreenState();
}

class _ProductEditorScreenState extends ConsumerState<ProductEditorScreen> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  String? _pharmacistId;
  String? _categoryId;
  final List<_VariantForm> _variants = [];
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final extra = GoRouterState.of(context).extra;
    if (extra is ManagedProduct) {
      _name.text = extra.name;
      _description.text = extra.description;
      _pharmacistId = extra.pharmacistId;
      _categoryId = extra.categoryId;
      for (final variant in extra.variants) {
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

  Future<void> _save() async {
    final pharmacistId = _pharmacistId;
    if (pharmacistId == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('A pharmacist is required.')),
      );
      return;
    }
    setState(() => _busy = true);
    final id = GoRouterState.of(context).pathParameters['productId'];
    try {
      final variants = _variants
          .where((v) => v.purity.text.trim().isNotEmpty)
          .map(
            (v) => VariantInput(
              id: v.id,
              purity: num.tryParse(v.purity.text.trim()) ?? 0,
              sizeLabel: v.size.text.trim(),
              price: Money(((num.tryParse(v.price.text.trim()) ?? 0) * 100).round()),
              stock: int.tryParse(v.stock.text.trim()) ?? 0,
              loadedStock: v.id == null ? null : v.loadedStock,
            ),
          )
          .toList();
      await ref.read(inventoryRepositoryProvider).saveProduct(
            ProductInput(
              id: id,
              pharmacistId: pharmacistId,
              categoryId: _categoryId,
              name: _name.text.trim(),
              description: _description.text.trim(),
              variants: variants,
              imageOrder: const [],
            ),
          );
      if (mounted) {
        ref.invalidate(adminProductsProvider(''));
        context.pop();
      }
    } on AppException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final id = GoRouterState.of(context).pathParameters['productId'];
    final pharmacists = ref.watch(adminPharmacistsProvider(''));
    final categories = ref.watch(categoriesProvider);
    return AdminScaffold(
      title: id == null ? 'Add product' : 'Product editor',
      index: 1,
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Images', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: List.generate(
              3,
              (_) => Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: LphColors.placeholder,
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Details', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
          const SizedBox(height: 10),
          TextField(
            controller: _description,
            maxLines: 3,
            decoration: const InputDecoration(labelText: 'Description'),
          ),
          const SizedBox(height: 10),
          AsyncState(
            value: categories,
            builder: (list) => DropdownButtonFormField<String?>(
              value: _categoryId,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                const DropdownMenuItem<String?>(value: null, child: Text('None')),
                ...list.map(
                  (c) => DropdownMenuItem<String?>(value: c.id, child: Text(c.name)),
                ),
              ],
              onChanged: (value) => setState(() => _categoryId = value),
            ),
          ),
          const SizedBox(height: 10),
          AsyncState(
            value: pharmacists,
            builder: (page) => DropdownButtonFormField<String?>(
              value: _pharmacistId,
              decoration: const InputDecoration(labelText: 'Pharmacist (required)'),
              items: page.items
                  .map(
                    (p) => DropdownMenuItem<String?>(value: p.id, child: Text(p.name)),
                  )
                  .toList(),
              onChanged: (value) => setState(() => _pharmacistId = value),
            ),
          ),
          const SizedBox(height: 16),
          const Text('Variants', style: TextStyle(fontWeight: FontWeight.w600)),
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
              onPressed: () async {
                try {
                  await ref.read(inventoryRepositoryProvider).setArchived(id, true);
                  context.pop();
                } on AppException catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                }
              },
              child: const Text('Archive product'),
            ),
            TextButton(
              onPressed: () async {
                try {
                  await ref.read(inventoryRepositoryProvider).deleteProduct(id);
                  context.pop();
                } on AppException catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
                }
              },
              child: const Text('Delete product',
                  style: TextStyle(color: LphColors.cancelled)),
            ),
          ],
        ],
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
                    decoration: const InputDecoration(labelText: 'Purity %', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: form.size,
                    decoration: const InputDecoration(labelText: 'Size', isDense: true),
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
                    decoration: const InputDecoration(labelText: 'Price', isDense: true),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: form.stock,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Stock', isDense: true),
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
              builder: (page) => ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                itemCount: page.items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, i) {
                  final order = page.items[i];
                  return Card(
                    child: ListTile(
                      title: Text('#${order.id.substring(0, 8).toUpperCase()}'),
                      subtitle: Text('${formatDate(order.createdAt)} · ${order.total.format()}'),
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

class AdminOrderDetailScreen extends ConsumerWidget {
  const AdminOrderDetailScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final id = GoRouterState.of(context).pathParameters['orderId'] ?? '';
    final detail = ref.watch(orderDetailProvider(id));
    return AdminScaffold(
      title: 'Order detail',
      index: 2,
      body: AsyncState(
        value: detail,
        builder: (value) {
          final order = value.order;
          final next = order.status.next;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text('Order #${order.id.substring(0, 8).toUpperCase()}',
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              Text(formatDate(order.createdAt), style: const TextStyle(color: LphColors.muted)),
              const SizedBox(height: 12),
              Text('Status: ${_statusName(order.status)}'),
              const SizedBox(height: 8),
              if (value.customer != null)
                Text('${value.customer!.fullName} · ${value.customer!.email}'),
              const SizedBox(height: 12),
              ...value.items.map(
                (item) => ListTile(
                  title: Text(item.productName),
                  subtitle: Text('${item.pharmacistName} · ${item.variantLabel} × ${item.qty}'),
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
                Text('Ship to: ${value.shippingAddress!.label}, ${value.shippingAddress!.city}'),
              if (order.cardLast4 != null) Text('Paid with ••••${order.cardLast4}'),
              const SizedBox(height: 16),
              if (next != null)
                FilledButton(
                  onPressed: () async {
                    await ref.read(orderRepositoryProvider).advance(order.id);
                    _refreshOrders(ref, order.id);
                  },
                  child: Text('Mark as ${_statusName(next).toLowerCase()}'),
                ),
              if (order.status.canAdminCancel)
                TextButton(
                  onPressed: () async {
                    try {
                      await ref.read(orderRepositoryProvider).cancel(order.id);
                      _refreshOrders(ref, order.id);
                    } on AppException catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                  },
                  child: const Text('Cancel order', style: TextStyle(color: LphColors.cancelled)),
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
  ConsumerState<AdminPharmacistsScreen> createState() => _AdminPharmacistsScreenState();
}

class _AdminPharmacistsScreenState extends ConsumerState<AdminPharmacistsScreen> {
  final _search = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pharmacists = ref.watch(adminPharmacistsProvider(_search.text.trim()));
    return AdminScaffold(
      title: 'Pharmacists',
      index: 3,
      floatingActionButton: FloatingActionButton(
        onPressed: () => context.go('/admin/pharmacists/new'),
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
                builder: (page) => ListView.separated(
                  itemCount: page.items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final p = page.items[i];
                    return Card(
                      child: ListTile(
                        title: Text(p.name),
                        subtitle: Text('${p.specialty ?? ''}${p.archived ? ' · Archived' : ''}'),
                        onTap: () => context.go('/admin/pharmacists/${p.id}', extra: p),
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
  ConsumerState<PharmacistEditorScreen> createState() => _PharmacistEditorScreenState();
}

class _PharmacistEditorScreenState extends ConsumerState<PharmacistEditorScreen> {
  final _name = TextEditingController();
  final _photo = TextEditingController();
  final _specialty = TextEditingController();
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    final extra = GoRouterState.of(context).extra;
    if (extra is Pharmacist) {
      _name.text = extra.name;
      _photo.text = extra.photoUrl;
      _specialty.text = extra.specialty ?? '';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _photo.dispose();
    _specialty.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _busy = true);
    final id = GoRouterState.of(context).pathParameters['pharmacistId'];
    try {
      await ref.read(inventoryRepositoryProvider).savePharmacist(
            PharmacistInput(
              id: id,
              name: _name.text.trim(),
              photoUrl: _photo.text.trim(),
              specialty: _specialty.text.trim().isEmpty ? null : _specialty.text.trim(),
            ),
          );
      if (mounted) {
        ref.invalidate(adminPharmacistsProvider(''));
        context.pop();
      }
    } on AppException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AdminScaffold(
        title: 'Pharmacist editor',
        index: 3,
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(controller: _photo, decoration: const InputDecoration(labelText: 'Photo URL')),
            const SizedBox(height: 10),
            TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
            const SizedBox(height: 10),
            TextField(
              controller: _specialty,
              decoration: const InputDecoration(labelText: 'Specialty (optional)'),
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _busy ? null : _save,
              child: Text(_busy ? 'Saving…' : 'Save'),
            ),
          ],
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
        onPressed: () => context.go('/admin/categories/new'),
        child: const Icon(Icons.add),
      ),
      body: AsyncState(
        value: categories,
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
                  icon: const Icon(Icons.delete_outline, color: LphColors.cancelled),
                  onPressed: () async {
                    try {
                      await ref.read(inventoryRepositoryProvider).deleteCategory(category.id);
                      ref.invalidate(categoriesProvider);
                    } on AppException catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text(e.message)));
                      }
                    }
                  },
                ),
                onTap: () => context.go('/admin/categories/${category.id}', extra: category),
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
  ConsumerState<CategoryEditorScreen> createState() => _CategoryEditorScreenState();
}

class _CategoryEditorScreenState extends ConsumerState<CategoryEditorScreen> {
  final _name = TextEditingController();
  final _icon = TextEditingController();

  @override
  void initState() {
    super.initState();
    final extra = GoRouterState.of(context).extra;
    if (extra is Category) {
      _name.text = extra.name;
      _icon.text = extra.icon ?? '';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _icon.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminScaffold(
        title: 'Category',
        index: 3,
        body: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              TextField(controller: _name, decoration: const InputDecoration(labelText: 'Name')),
              const SizedBox(height: 10),
              TextField(
                controller: _icon,
                decoration: const InputDecoration(labelText: 'Icon (Material icon name)'),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () async {
                  await ref.read(inventoryRepositoryProvider).saveCategory(
                        CategoryInput(
                          id: GoRouterState.of(context).pathParameters['categoryId'],
                          name: _name.text.trim(),
                          icon: _icon.text.trim().isEmpty ? null : _icon.text.trim(),
                        ),
                      );
                  ref.invalidate(categoriesProvider);
                  if (mounted) context.pop();
                },
                child: const Text('Save'),
              ),
            ],
          ),
        ),
      );
}

class AdminCustomersScreen extends ConsumerStatefulWidget {
  const AdminCustomersScreen({super.key});

  @override
  ConsumerState<AdminCustomersScreen> createState() => _AdminCustomersScreenState();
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
                builder: (page) => ListView.separated(
                  itemCount: page.items.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final customer = page.items[i];
                    return Card(
                      child: ListTile(
                        title: Text(customer.fullName),
                        subtitle: Text('${customer.email} · ${customer.orderCount} orders'),
                        trailing: TextButton(
                          onPressed: () async {
                            await ref.read(adminRepositoryProvider).setBanned(
                                  customer.id,
                                  !customer.isBanned,
                                );
                            ref.invalidate(adminCustomersProvider(_search.text.trim()));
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
  ConsumerState<AdminSettingsScreen> createState() => _AdminSettingsScreenState();
}

class _AdminSettingsScreenState extends ConsumerState<AdminSettingsScreen> {
  final _fee = TextEditingController();
  bool _ready = false;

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
        builder: (_) => Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _fee,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Shipping fee per order',
                  hintText: '₱50.00',
                ),
              ),
              const SizedBox(height: 8),
              const Text('Applies to new orders only',
                  style: TextStyle(fontSize: 11, color: LphColors.muted)),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () async {
                  try {
                    await ref
                        .read(adminRepositoryProvider)
                        .setShippingFee(Money.parse(_fee.text.trim()));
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
                child: const Text('Log out', style: TextStyle(color: LphColors.cancelled)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class AdminMoreScreen extends StatelessWidget {
  const AdminMoreScreen({super.key});

  @override
  Widget build(BuildContext context) => AdminScaffold(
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
          ],
        ),
      );
}
