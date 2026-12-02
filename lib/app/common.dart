import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../core/app_exception.dart';
import '../core/order_math.dart';
import '../core/order_status.dart';
import '../core/tier.dart';
import '../data/providers.dart';
import '../models/cart.dart';
import 'providers.dart';
import 'theme.dart';

String formatDate(DateTime value) => DateFormat('MMM d, yyyy').format(value);

class TierBadge extends StatelessWidget {
  const TierBadge({super.key, required this.tier, this.purity, this.large = false});

  final Tier tier;
  final num? purity;
  final bool large;

  @override
  Widget build(BuildContext context) {
    final color = switch (tier) {
      Tier.street => LphColors.street,
      Tier.pharma => LphColors.pharma,
      Tier.blueSky => LphColors.blueSky,
    };
    final name = switch (tier) {
      Tier.street => 'Street',
      Tier.pharma => 'Pharma',
      Tier.blueSky => 'Blue Sky',
    };
    final label = purity == null ? name : '$name · ${purity!.toStringAsFixed(1)}%';
    return Container(
      padding: EdgeInsets.symmetric(horizontal: large ? 12 : 8, vertical: large ? 6 : 4),
      decoration: BoxDecoration(
        color: color,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: Colors.white,
          fontSize: large ? 13 : 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}

class StatusChip extends StatelessWidget {
  const StatusChip({super.key, required this.status});

  final OrderStatus status;

  @override
  Widget build(BuildContext context) {
    final color = switch (status) {
      OrderStatus.paid => LphColors.blue,
      OrderStatus.packed => LphColors.pharma,
      OrderStatus.shipped => LphColors.blueSky,
      OrderStatus.delivered => LphColors.delivered,
      OrderStatus.cancelled => LphColors.cancelled,
    };
    final label = switch (status) {
      OrderStatus.paid => 'Paid',
      OrderStatus.packed => 'Packed',
      OrderStatus.shipped => 'Shipped',
      OrderStatus.delivered => 'Delivered',
      OrderStatus.cancelled => 'Cancelled',
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(8)),
      child: Text(
        label,
        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w600),
      ),
    );
  }
}

class OfflineBanner extends ConsumerWidget {
  const OfflineBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final online = ref.watch(connectivityProvider).value ?? true;
    if (online) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: LphColors.red,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      child: const Text(
        "You're offline. Showing saved data.",
        style: TextStyle(color: Colors.white, fontSize: 12),
      ),
    );
  }
}

class AsyncState<T> extends StatelessWidget {
  const AsyncState({
    super.key,
    required this.value,
    required this.builder,
    this.retry,
  });

  final AsyncValue<T> value;
  final Widget Function(T data) builder;
  final VoidCallback? retry;

  @override
  Widget build(BuildContext context) {
    return value.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, stack) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                error is AppException ? error.message : 'Something went wrong. Please try again.',
                textAlign: TextAlign.center,
                style: const TextStyle(color: LphColors.cancelled),
              ),
              if (retry != null) ...[
                const SizedBox(height: 12),
                OutlinedButton(onPressed: retry, child: const Text('Retry')),
              ],
            ],
          ),
        ),
      ),
      data: builder,
    );
  }
}

/// Customer shell: top bar with logo/cart, bottom nav with Search and Profile.
class CustomerScaffold extends ConsumerWidget {
  const CustomerScaffold({
    super.key,
    required this.title,
    required this.body,
    this.index = 0,
    this.showBack = false,
    this.floatingActionButton,
  });

  final String title;
  final Widget body;
  final int index;
  final bool showBack;
  final Widget? floatingActionButton;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final cart = ref.watch(cartProvider).value;
    final count = cart?.itemCount ?? 0;

    return Scaffold(
      appBar: AppBar(
        leading: showBack
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () => popOrGo(context, '/home'),
              )
            : null,
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Image.asset(
              'assets/image_2026-11-28_213107167-removebg-preview.png',
              height: 32,
              semanticLabel: 'Los Pollos Hermanos logo',
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
            const SizedBox(width: 8),
            Flexible(child: Text(title, overflow: TextOverflow.ellipsis)),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Cart',
            onPressed: () => context.go('/cart'),
            icon: Badge(
              isLabelVisible: count > 0,
              label: Text('$count'),
              child: const Icon(Icons.shopping_cart_outlined),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          const OfflineBanner(),
          Expanded(child: body),
        ],
      ),
      floatingActionButton: floatingActionButton,
      bottomNavigationBar: NavigationBar(
        selectedIndex: index,
        onDestinationSelected: (i) => context.go(i == 0 ? '/home' : '/profile'),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.search), label: 'Search'),
          NavigationDestination(icon: Icon(Icons.person_outline), label: 'Profile'),
        ],
      ),
    );
  }
}

class PriceSummary extends StatelessWidget {
  const PriceSummary({super.key, required this.quote});

  final OrderQuote quote;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            _row('Subtotal', quote.subtotal.format()),
            _row('Shipping', quote.shippingFee.format()),
            const Divider(),
            _row('Total', quote.total.format(), bold: true),
          ],
        ),
      ),
    );
  }

  Widget _row(String label, String value, {bool bold = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(
            label,
            style: TextStyle(color: bold ? LphColors.ink : LphColors.muted),
          ),
          Text(
            value,
            style: TextStyle(
              fontSize: bold ? 16 : 14,
              fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
              color: bold ? LphColors.blue : LphColors.ink,
            ),
          ),
        ],
      ),
    );
  }
}

String stockLabel(int stock) {
  if (stock <= 0) return 'Out of stock';
  if (stock <= 5) return 'Only $stock left';
  return '$stock in stock';
}

bool isAvailable(CartLine line) => line.availability is LineOk;

/// Caps content width so forms and text don't stretch edge to edge on the Tab A7.
class MaxWidth extends StatelessWidget {
  const MaxWidth({super.key, required this.child, this.maxWidth = 600});
  final Widget child;
  final double maxWidth;

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(constraints: BoxConstraints(maxWidth: maxWidth), child: child),
      );
}

/// Routes are flat and often opened with `go`, so there may be nothing to pop.
void popOrGo(BuildContext context, String fallback) =>
    context.canPop() ? context.pop() : context.go(fallback);
