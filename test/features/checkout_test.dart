import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:los_pollos_hermanos/app/providers.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/core/card_validator.dart';
import 'package:los_pollos_hermanos/core/money.dart';
import 'package:los_pollos_hermanos/core/order_math.dart';
import 'package:los_pollos_hermanos/core/order_status.dart';
import 'package:los_pollos_hermanos/core/tier.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/data/repositories.dart';
import 'package:los_pollos_hermanos/features/customer/cart_checkout_screens.dart';
import 'package:los_pollos_hermanos/models/account.dart';
import 'package:los_pollos_hermanos/models/app_user.dart';
import 'package:los_pollos_hermanos/models/cart.dart';
import 'package:los_pollos_hermanos/models/order.dart';

class _Repo implements CheckoutRepository {
  _Repo(this.failures);
  final List<AppException> failures;
  final ids = <String>[];
  final addressIds = <String>[];
  final cardIds = <String>[];

  /// When set, placeOrder waits for it (simulates a slow request).
  Completer<void>? gate;

  @override
  Future<Order> placeOrder({
    required String orderId,
    required String addressId,
    required String cardId,
  }) async {
    ids.add(orderId);
    addressIds.add(addressId);
    cardIds.add(cardId);
    await gate?.future;
    if (failures.isNotEmpty) throw failures.removeAt(0);
    return Order(
      id: orderId,
      status: OrderStatus.paid,
      subtotal: const Money(100),
      shippingFee: const Money(0),
      total: const Money(100),
      createdAt: DateTime(2026),
    );
  }

  @override
  Future<Money> shippingFee() async => const Money(0);
}

const _q = OrderQuote(
  subtotal: Money(100),
  shippingFee: Money(0),
  total: Money(100),
);
const _line = CartLine(
  variantId: 'v1',
  productId: 'p1',
  productName: 'Paracetamol',
  pharmacistName: 'Ph',
  variantLabel: '500mg x20',
  tier: Tier.street,
  unitPrice: Money(100),
  qty: 1,
);

const _u1 = AppUser(id: 'u1', email: 'a@x.test', fullName: 'A');
const _u2 = AppUser(id: 'u2', email: 'b@x.test', fullName: 'B');

Address _addr(String id, bool isDefault) => Address(
  id: id,
  label: 'Label $id',
  line1: 'Line $id',
  city: 'C',
  province: 'P',
  postalCode: '1',
  isDefault: isDefault,
);

SavedCard _card(String id, String last4, bool isDefault) => SavedCard(
  id: id,
  brand: CardBrand.visa,
  last4: last4,
  expMonth: 1,
  expYear: 2030,
  isDefault: isDefault,
);

ProviderContainer makeContainer(
  _Repo repo, {
  bool online = true,
  CartLine line = _line,
  List<Address>? addresses,
  List<SavedCard>? cards,
  Stream<AppUser?>? user,
}) {
  final c = ProviderContainer(
    overrides: [
      currentUserProvider.overrideWith((_) => user ?? Stream.value(_u1)),
      checkoutRepositoryProvider.overrideWithValue(repo),
      cartProvider.overrideWith(
        (_) => Stream.value(Cart(lines: [line], quote: _q)),
      ),
      addressesProvider.overrideWith(
        (_) async => addresses ?? [_addr('a1', true)],
      ),
      cardsProvider.overrideWith(
        (_) async => cards ?? [_card('c1', '4242', true)],
      ),
      connectivityProvider.overrideWith((_) => Stream.value(online)),
    ],
  );
  addTearDown(c.dispose);
  return c;
}

/// Pumps a fresh Checkout screen on [container] (a new GoRouter each call, like re-entering).
Future<void> pumpOn(WidgetTester t, ProviderContainer container) async {
  final router = GoRouter(
    routes: [
      GoRoute(path: '/', builder: (_, _) => const CheckoutScreen()),
      GoRoute(
        path: '/order-placed',
        builder: (_, _) => const OrderPlacedScreen(),
      ),
      GoRoute(path: '/orders', builder: (_, _) => const Text('ORDERS PAGE')),
      GoRoute(path: '/cart', builder: (_, _) => const Text('CART PAGE')),
    ],
  );
  await t.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await t.pumpAndSettle();
}

Future<_Repo> pump(
  WidgetTester t,
  List<AppException> failures, {
  bool online = true,
  CartLine line = _line,
}) async {
  final repo = _Repo(failures);
  await pumpOn(t, makeContainer(repo, online: online, line: line));
  return repo;
}

Future<void> tapPlace(WidgetTester t) async {
  await t.tap(find.text('Place order'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('retry after an error reuses the same orderId', (t) async {
    final repo = await pump(t, [const CardDeclinedException()]);
    await tapPlace(t);
    expect(
      find.text('Your card was declined. Try another card.'),
      findsOneWidget,
    );
    await tapPlace(t);
    expect(repo.ids.length, 2);
    expect(repo.ids[1], repo.ids[0]);
    expect(find.text('Order placed!'), findsOneWidget);
  });

  testWidgets('order placed shows the order number and total', (t) async {
    final repo = await pump(t, []);
    await tapPlace(t);
    expect(
      find.text('#${repo.ids[0].substring(0, 8).toUpperCase()}'),
      findsOneWidget,
    );
    expect(
      find.text('Total paid ${const Money(100).format()}'),
      findsOneWidget,
    );
  });

  testWidgets('the pending id survives leaving and re-entering Checkout', (
    t,
  ) async {
    final repo = _Repo([const UnknownException('timeout')]);
    final c = makeContainer(repo);
    await pumpOn(t, c);
    await tapPlace(t);
    await t.pumpWidget(const SizedBox());
    await pumpOn(t, c);
    await tapPlace(t);
    expect(repo.ids[1], repo.ids[0]);
    // success cleared it: the next checkout gets a new id
    await pumpOn(t, c);
    await tapPlace(t);
    expect(repo.ids.length, 3);
    expect(repo.ids[2], isNot(repo.ids[0]));
  });

  testWidgets('sold out refreshes the cart', (t) async {
    final repo = _Repo([const OutOfStockException('v1')]);
    var builds = 0;
    final c = makeContainer(repo);
    c.listen(cartProvider, (_, _) => builds++);
    await pumpOn(t, c);
    final before = builds;
    await tapPlace(t);
    expect(builds, greaterThan(before));
  });

  testWidgets('place order is disabled offline, with a reason', (t) async {
    await pump(t, [], online: false);
    final btn = t.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Place order'),
    );
    expect(btn.onPressed, isNull);
    expect(
      find.text("You're offline. Connect to the internet to do this."),
      findsOneWidget,
    );
  });

  testWidgets('place order is disabled when the cart cannot check out', (
    t,
  ) async {
    await pump(
      t,
      [],
      line: _line.copyWith(availability: const LineAvailability.outOfStock()),
    );
    final btn = t.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Place order'),
    );
    expect(btn.onPressed, isNull);
    expect(find.textContaining('unavailable'), findsOneWidget);
  });

  testWidgets('sold out names the variant', (t) async {
    await pump(t, [const OutOfStockException('v1')]);
    await tapPlace(t);
    expect(
      find.text(
        "Paracetamol 500mg x20 just sold out. We've updated your cart.",
      ),
      findsOneWidget,
    );
  });

  testWidgets('unavailable names the variant', (t) async {
    await pump(t, [const UnavailableException('v1')]);
    await tapPlace(t);
    expect(
      find.text('Paracetamol 500mg x20 is no longer available.'),
      findsOneWidget,
    );
  });

  testWidgets('unknown variant falls back to the generic message', (t) async {
    await pump(t, [const OutOfStockException('zzz')]);
    await tapPlace(t);
    expect(find.text(const OutOfStockException('zzz').message), findsOneWidget);
  });

  testWidgets('banned shows its message', (t) async {
    await pump(t, [const BannedException()]);
    await tapPlace(t);
    expect(find.text(const BannedException().message), findsOneWidget);
  });

  testWidgets('order placed without extra shows a My orders fallback', (
    t,
  ) async {
    final router = GoRouter(
      initialLocation: '/order-placed',
      routes: [
        GoRoute(
          path: '/order-placed',
          builder: (_, __) => const OrderPlacedScreen(),
        ),
        GoRoute(path: '/orders', builder: (_, __) => const Text('ORDERS PAGE')),
      ],
    );
    await t.pumpWidget(MaterialApp.router(routerConfig: router));
    await t.pumpAndSettle();
    expect(find.text('Order placed!'), findsNothing);
    await t.tap(find.text('My orders'));
    await t.pumpAndSettle();
    expect(find.text('ORDERS PAGE'), findsOneWidget);
  });

  testWidgets('back goes to /cart when there is nothing to pop', (t) async {
    await pump(t, []);
    await t.tap(find.byIcon(Icons.arrow_back));
    await t.pumpAndSettle();
    expect(find.text('CART PAGE'), findsOneWidget);
  });

  testWidgets('back arrow is disabled while the order is being placed', (
    t,
  ) async {
    final repo = _Repo([])..gate = Completer();
    await pumpOn(t, makeContainer(repo));
    await t.tap(find.text('Place order'));
    await t.pump();
    expect(
      t
          .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.arrow_back))
          .onPressed,
      isNull,
    );
    repo.gate!.complete();
    await t.pumpAndSettle();
  });

  testWidgets('disposing mid-request still clears the pending id', (t) async {
    final repo = _Repo([])..gate = Completer();
    final c = makeContainer(repo);
    await pumpOn(t, c);
    await t.tap(find.text('Place order'));
    await t.pump();
    expect(c.read(pendingOrderIdProvider), isNotNull);
    await t.pumpWidget(const SizedBox());
    repo.gate!.complete();
    await t.pumpAndSettle();
    expect(c.read(pendingOrderIdProvider), isNull);
    expect(t.takeException(), isNull);
  });

  testWidgets('a picked address and card win over the earlier default', (
    t,
  ) async {
    final repo = _Repo([]);
    await pumpOn(
      t,
      makeContainer(
        repo,
        addresses: [_addr('a1', true), _addr('a2', false)],
        cards: [_card('c1', '1111', true), _card('c2', '2222', false)],
      ),
    );
    await t.tap(find.text('Change').first);
    await t.pumpAndSettle();
    await t.tap(find.textContaining('Line a2'));
    await t.pumpAndSettle();
    await t.tap(find.text('Change').last);
    await t.pumpAndSettle();
    await t.tap(find.textContaining('2222'));
    await t.pumpAndSettle();
    expect(find.textContaining('Label a2'), findsOneWidget);
    expect(find.textContaining('Label a1'), findsNothing);
    expect(find.textContaining('2222'), findsOneWidget);
    await tapPlace(t);
    expect(repo.addressIds, ['a2']);
    expect(repo.cardIds, ['c2']);
  });

  test('the pending id resets when the user changes', () async {
    final users = StreamController<AppUser?>();
    addTearDown(users.close);
    final c = makeContainer(_Repo([]), user: users.stream);
    c.listen(currentUserProvider, (_, _) {});
    users.add(_u1);
    await Future<void>.delayed(Duration.zero);
    final first = c.read(pendingOrderIdProvider.notifier).ensure();
    expect(c.read(pendingOrderIdProvider.notifier).ensure(), first);
    users.add(_u2);
    await Future<void>.delayed(Duration.zero);
    expect(c.read(pendingOrderIdProvider), isNull);
    expect(c.read(pendingOrderIdProvider.notifier).ensure(), isNot(first));
  });
}
