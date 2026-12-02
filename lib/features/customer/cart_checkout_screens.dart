import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';

import '../../app/common.dart';
import '../../app/providers.dart';
import '../../app/theme.dart';
import '../../core/app_exception.dart';
import '../../data/providers.dart';
import '../../models/account.dart';
import '../../models/cart.dart';
import '../../models/order.dart';

class CartScreen extends ConsumerWidget {
  const CartScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider);
    final online = ref.watch(connectivityProvider).value ?? true;

    return CustomerScaffold(
      title: 'Cart',
      index: 0,
      showBack: true,
      body: AsyncState(
        value: cart,
        retry: () => ref.invalidate(cartProvider),
        builder: (value) {
          if (value.lines.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Your cart is empty'),
                  TextButton(
                    onPressed: () => context.go('/home'),
                    child: const Text('Browse medicines'),
                  ),
                ],
              ),
            );
          }
          return Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: ListView.separated(
                    itemCount: value.lines.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (context, i) =>
                        _CartLineTile(line: value.lines[i]),
                  ),
                ),
                const SizedBox(height: 12),
                PriceSummary(quote: value.quote),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: value.canCheckout && online
                      ? () => context.go('/checkout')
                      : null,
                  child: const Text('Checkout'),
                ),
                if (!online)
                  const Padding(
                    padding: EdgeInsets.only(top: 8),
                    child: Text(
                      "You're offline. Connect to the internet to do this.",
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: LphColors.cancelled,
                        fontSize: 12,
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _CartLineTile extends ConsumerWidget {
  const _CartLineTile({required this.line});

  final CartLine line;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final note = switch (line.availability) {
      LineOk() => null,
      LineOutOfStock() => 'Out of stock — excluded from total',
      LineReducedStock(max: final m) => 'Only $m left, quantity updated',
      LineUnavailable() => 'No longer available',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: line.imageUrl == null
                  ? Container(
                      width: 56,
                      height: 56,
                      color: LphColors.placeholder,
                    )
                  : Image.network(
                      line.imageUrl!,
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) =>
                          Container(color: LphColors.placeholder),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    line.productName,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    line.pharmacistName,
                    style: const TextStyle(
                      fontSize: 11,
                      color: LphColors.muted,
                    ),
                  ),
                  Text(
                    '${line.variantLabel} · ${line.unitPrice.format()}',
                    style: const TextStyle(fontSize: 12, color: LphColors.blue),
                  ),
                  if (note != null)
                    Text(
                      note,
                      style: const TextStyle(
                        fontSize: 11,
                        color: LphColors.cancelled,
                      ),
                    ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                        onPressed: () => ref
                            .read(cartRepositoryProvider)
                            .setQty(line.variantId, line.qty - 1),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                      Text('${line.qty}'),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline, size: 20),
                        onPressed: () => ref
                            .read(cartRepositoryProvider)
                            .setQty(line.variantId, line.qty + 1),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 32,
                          minHeight: 32,
                        ),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => ref
                            .read(cartRepositoryProvider)
                            .remove(line.variantId),
                        child: const Text('Remove'),
                      ),
                    ],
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

/// The id of an order attempt that has not succeeded yet. It outlives the screen so a
/// retry after a lost response (even after leaving Checkout) hits place_order's
/// idempotent path instead of creating a second order.
class PendingOrderId extends Notifier<String?> {
  @override
  String? build() {
    // Reset when the signed-in user changes so one user's id is never reused by another.
    ref.watch(currentUserProvider.select((u) => u.value?.id));
    return null;
  }

  String ensure() => state ??= const Uuid().v4();

  void clear() => state = null;
}

final pendingOrderIdProvider = NotifierProvider<PendingOrderId, String?>(
  PendingOrderId.new,
);

class CheckoutScreen extends ConsumerStatefulWidget {
  const CheckoutScreen({super.key});

  @override
  ConsumerState<CheckoutScreen> createState() => _CheckoutScreenState();
}

class _CheckoutScreenState extends ConsumerState<CheckoutScreen> {
  String? _addressId;
  String? _cardId;
  bool _busy = false;

  Address? _address(List<Address> list) {
    if (list.isEmpty) return null;
    return list.where((a) => a.id == _addressId).firstOrNull ??
        list.where((a) => a.isDefault).firstOrNull ??
        list.first;
  }

  SavedCard? _card(List<SavedCard> list) {
    if (list.isEmpty) return null;
    return list.where((c) => c.id == _cardId).firstOrNull ??
        list.where((c) => c.isDefault).firstOrNull ??
        list.first;
  }

  Future<void> _pickAddress(List<Address> list) async {
    final picked = await showDialog<Address>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Deliver to'),
        children: [
          ...list.map(
            (a) => SimpleDialogOption(
              onPressed: () => Navigator.pop(context, a),
              child: Text('${a.label} — ${a.line1}, ${a.city}'),
            ),
          ),
        ],
      ),
    );
    if (picked != null && mounted) setState(() => _addressId = picked.id);
  }

  Future<void> _pickCard(List<SavedCard> list) async {
    final picked = await showDialog<SavedCard>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('Pay with'),
        children: [
          ...list.map(
            (c) => SimpleDialogOption(
              onPressed: () => Navigator.pop(context, c),
              child: Text('${c.brand.name.toUpperCase()} •••• ${c.last4}'),
            ),
          ),
        ],
      ),
    );
    if (picked != null && mounted) setState(() => _cardId = picked.id);
  }

  @override
  Widget build(BuildContext context) {
    final cart = ref.watch(cartProvider);
    final addresses = ref.watch(addressesProvider);
    final cards = ref.watch(cardsProvider);
    final online = ref.watch(connectivityProvider).value ?? true;
    final loaded = cart.value;
    final canCheckout = loaded?.canCheckout ?? false;
    final blocked = loaded != null && loaded.lines.isNotEmpty && !canCheckout;
    final hasBoth =
        _address(ref.read(addressesProvider).value ?? <Address>[]) != null &&
        _card(ref.read(cardsProvider).value ?? <SavedCard>[]) != null;

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _busy ? null : () => popOrGo(context, '/cart'),
          ),
          title: const Text('Checkout'),
        ),
        body: SingleChildScrollView(
          child: MaxWidth(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const OfflineBanner(),
                  const Text(
                    'Deliver to',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  AsyncState(
                    value: addresses,
                    retry: () => ref.invalidate(addressesProvider),
                    builder: (list) {
                      final selected = _address(list);
                      if (selected == null) {
                        return const Card(
                          child: ListTile(title: Text('Add an address')),
                        );
                      }
                      return Card(
                        child: ListTile(
                          title: Text('${selected.label} · ${selected.city}'),
                          subtitle: Text(
                            '${selected.line1}, ${selected.province} ${selected.postalCode}',
                          ),
                          trailing: TextButton(
                            onPressed: () => _pickAddress(list),
                            child: const Text('Change'),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Pay with',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  AsyncState(
                    value: cards,
                    retry: () => ref.invalidate(cardsProvider),
                    builder: (list) {
                      final selected = _card(list);
                      if (selected == null) {
                        return const Card(
                          child: ListTile(title: Text('Add a card')),
                        );
                      }
                      return Card(
                        child: ListTile(
                          title: Text(
                            '${selected.brand.name.toUpperCase()} •••• ${selected.last4} · '
                            '${selected.expMonth.toString().padLeft(2, '0')}/${selected.expYear % 100}',
                          ),
                          subtitle: const Text('Mock payments only.'),
                          trailing: TextButton(
                            onPressed: () => _pickCard(list),
                            child: const Text('Change'),
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'Order summary',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 8),
                  AsyncState(
                    value: cart,
                    retry: () => ref.invalidate(cartProvider),
                    builder: (value) => PriceSummary(quote: value.quote),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: _busy || !hasBoth || !online || !canCheckout
                        ? null
                        : _placeOrder,
                    child: Text(_busy ? 'Processing payment…' : 'Place order'),
                  ),
                  if (!online || blocked)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        !online
                            ? "You're offline. Connect to the internet to do this."
                            : 'Some items in your cart are unavailable. Review your cart first.',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: LphColors.cancelled,
                          fontSize: 12,
                        ),
                      ),
                    ),
                  const SizedBox(height: 8),
                  const Text(
                    'Mock payments only. Retrying never charges twice.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 11, color: LphColors.muted),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String _messageFor(AppException e, List<CartLine> lines) {
    final id = switch (e) {
      OutOfStockException(:final variantId) => variantId,
      UnavailableException(:final variantId) => variantId,
      _ => null,
    };
    final line = lines.where((l) => l.variantId == id).firstOrNull;
    if (line == null) return e.message;
    final name = '${line.productName} ${line.variantLabel}';
    return e is OutOfStockException
        ? "$name just sold out. We've updated your cart."
        : '$name is no longer available.';
  }

  Future<void> _placeOrder() async {
    // Read everything from ref/context BEFORE the await: the screen may be disposed mid-request.
    final container = ProviderScope.containerOf(context);
    final pending = ref.read(pendingOrderIdProvider.notifier);
    final repo = ref.read(checkoutRepositoryProvider);
    final router = GoRouter.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final addressId = _address(ref.read(addressesProvider).value ?? <Address>[])
        ?.id;
    final cardId = _card(ref.read(cardsProvider).value ?? <SavedCard>[])?.id;
    if (addressId == null || cardId == null) return;
    setState(() => _busy = true);
    final orderId = pending.ensure();
    try {
      final order = await repo.placeOrder(
        orderId: orderId,
        addressId: addressId,
        cardId: cardId,
      );
      pending.clear();
      if (mounted) router.go('/order-placed', extra: order);
    } on AppException catch (e) {
      final lines =
          container.read(cartProvider).value?.lines ?? const <CartLine>[];
      final message = _messageFor(e, lines);
      if (e is OutOfStockException || e is UnavailableException) {
        container.invalidate(cartProvider);
      }
      if (mounted) messenger.showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class OrderPlacedScreen extends StatelessWidget {
  const OrderPlacedScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final order = GoRouterState.of(context).extra;
    final actual = order is Order ? order : null;
    if (actual == null) {
      return Scaffold(
        backgroundColor: LphColors.background,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text("We couldn't load your order details."),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => context.go('/orders'),
                child: const Text('My orders'),
              ),
            ],
          ),
        ),
      );
    }
    final number =
        '#${actual.id.substring(0, actual.id.length < 8 ? actual.id.length : 8).toUpperCase()}';
    return Scaffold(
      backgroundColor: LphColors.background,
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 112,
                height: 112,
                decoration: const BoxDecoration(
                  color: LphColors.delivered,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check, color: Colors.white, size: 56),
              ),
              const SizedBox(height: 24),
              const Text(
                'Order placed!',
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(number, style: const TextStyle(color: LphColors.muted)),
              const SizedBox(height: 8),
              Text(
                'Total paid ${actual.total.format()}',
                style: const TextStyle(
                  color: LphColors.blue,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: () => context.go('/orders/${actual.id}'),
                child: const Text('View order'),
              ),
              TextButton(
                onPressed: () => context.go('/home'),
                child: const Text('Keep shopping'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
