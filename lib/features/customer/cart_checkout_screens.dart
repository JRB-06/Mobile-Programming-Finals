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
                    itemBuilder: (context, i) => _CartLineTile(line: value.lines[i]),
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
                      style: TextStyle(color: LphColors.cancelled, fontSize: 12),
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
                  ? Container(width: 56, height: 56, color: LphColors.placeholder)
                  : Image.network(
                      line.imageUrl!,
                      width: 56,
                      height: 56,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Container(color: LphColors.placeholder),
                    ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(line.productName, style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(line.pharmacistName, style: const TextStyle(fontSize: 11, color: LphColors.muted)),
                  Text('${line.variantLabel} · ${line.unitPrice.format()}',
                      style: const TextStyle(fontSize: 12, color: LphColors.blue)),
                  if (note != null)
                    Text(note, style: const TextStyle(fontSize: 11, color: LphColors.cancelled)),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.remove_circle_outline, size: 20),
                        onPressed: () => ref
                            .read(cartRepositoryProvider)
                            .setQty(line.variantId, line.qty - 1),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      ),
                      Text('${line.qty}'),
                      IconButton(
                        icon: const Icon(Icons.add_circle_outline, size: 20),
                        onPressed: () => ref
                            .read(cartRepositoryProvider)
                            .setQty(line.variantId, line.qty + 1),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () => ref.read(cartRepositoryProvider).remove(line.variantId),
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
    for (final a in list) {
      if (a.id == _addressId || a.isDefault) return a;
    }
    return list.first;
  }

  SavedCard? _card(List<SavedCard> list) {
    if (list.isEmpty) return null;
    for (final c in list) {
      if (c.id == _cardId || c.isDefault) return c;
    }
    return list.first;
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
    final hasBoth =
        _address(ref.read(addressesProvider).value ?? <Address>[]) != null &&
            _card(ref.read(cardsProvider).value ?? <SavedCard>[]) != null;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => context.pop()),
        title: const Text('Checkout'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const OfflineBanner(),
            const Text('Deliver to', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            AsyncState(
              value: addresses,
              builder: (list) {
                final selected = _address(list);
                if (selected == null) {
                  return const Card(child: ListTile(title: Text('Add an address')));
                }
                return Card(
                  child: ListTile(
                    title: Text('${selected.label} · ${selected.city}'),
                    subtitle: Text('${selected.line1}, ${selected.province} ${selected.postalCode}'),
                    trailing: TextButton(
                      onPressed: () => _pickAddress(list),
                      child: const Text('Change'),
                    ),
                  ),
                );
              },
            ),
            const SizedBox(height: 12),
            const Text('Pay with', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            AsyncState(
              value: cards,
              builder: (list) {
                final selected = _card(list);
                if (selected == null) {
                  return const Card(child: ListTile(title: Text('Add a card')));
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
            const Text('Order summary', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            AsyncState(
              value: cart,
              builder: (value) => PriceSummary(quote: value.quote),
            ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _busy || !hasBoth ? null : _placeOrder,
              child: Text(_busy ? 'Processing payment…' : 'Place order'),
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
    );
  }

  Future<void> _placeOrder() async {
    final addressId = _addressId ?? _address(ref.read(addressesProvider).value ?? <Address>[])?.id;
    final cardId = _cardId ?? _card(ref.read(cardsProvider).value ?? <SavedCard>[])?.id;
    if (addressId == null || cardId == null) return;
    setState(() => _busy = true);
    final orderId = const Uuid().v4();
    try {
      final order = await ref.read(checkoutRepositoryProvider).placeOrder(
            orderId: orderId,
            addressId: addressId,
            cardId: cardId,
          );
      if (mounted) context.go('/order-placed', extra: order);
    } on AppException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
      }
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
    final number = actual == null
        ? ''
        : '#${actual.id.substring(0, actual.id.length < 8 ? actual.id.length : 8).toUpperCase()}';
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
              const Text('Order placed!', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Text(number, style: const TextStyle(color: LphColors.muted)),
              const SizedBox(height: 8),
              if (actual != null)
                Text('Total paid ${actual.total.format()}',
                    style: const TextStyle(color: LphColors.blue, fontWeight: FontWeight.w600)),
              const SizedBox(height: 24),
              FilledButton(
                onPressed: actual == null ? null : () => context.go('/orders/${actual.id}'),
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
