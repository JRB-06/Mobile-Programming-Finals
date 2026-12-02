import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/fake/fake_account_repository.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/features/customer/profile_screens.dart';

class _FailingAccount extends FakeAccountRepository {
  _FailingAccount(super.store);

  @override
  Future<void> setDefaultCard(String id) => throw const PermissionException();

  @override
  Future<void> deleteCard(String id) => throw const PermissionException();
}

FakeStore _store({bool banned = false}) {
  final s = FakeStore.seeded(latency: Duration.zero);
  s.currentUserId = SeedIds.customerId;
  if (banned) {
    s.users[SeedIds.customerId] = s.users[SeedIds.customerId]!.copyWith(
      isBanned: true,
    );
  }
  return s;
}

Future<void> _pump(
  WidgetTester t,
  FakeStore store,
  String location, {
  bool failingAccount = false,
}) async {
  t.view.physicalSize = const Size(800, 1280);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(
        path: '/orders/:orderId',
        builder: (_, _) => const OrderDetailScreen(),
      ),
      GoRoute(
        path: '/reviews/:orderItemId',
        builder: (_, _) => const WriteReviewScreen(),
      ),
      GoRoute(
        path: '/',
        builder: (c, _) => Scaffold(
          body: TextButton(
            onPressed: () => c.push(
              '/reviews/${SeedIds.unreviewedDeliveredItemId}',
              extra: {'product': 'P', 'variant': 'V'},
            ),
            child: const Text('open review'),
          ),
        ),
      ),
      GoRoute(path: '/profile', builder: (_, _) => const ProfileScreen()),
      GoRoute(path: '/auth/login', builder: (_, _) => const Scaffold(body: Text('LOGIN PAGE'))),
      GoRoute(path: '/orders', builder: (_, _) => const Scaffold(body: Text('ORDERS PAGE'))),
      GoRoute(path: '/addresses', builder: (_, _) => const AddressesScreen()),
      GoRoute(path: '/addresses/new', builder: (_, _) => const AddressEditorScreen()),
      GoRoute(path: '/cards', builder: (_, _) => const CardsScreen()),
      GoRoute(path: '/cards/new', builder: (_, _) => const AddCardScreen()),
    ],
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        useFakeDataProvider.overrideWithValue(true),
        fakeStoreProvider.overrideWithValue(store),
        if (failingAccount)
          accountRepositoryProvider.overrideWithValue(_FailingAccount(store)),
      ],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await t.pumpAndSettle();
}

const _notice = 'Your account is suspended. You can browse but not buy.';
final _delivered = '/orders/${SeedIds.deliveredOrderId}';

void main() {
  testWidgets('banned: order detail shows notice and no Write review', (
    t,
  ) async {
    await _pump(t, _store(banned: true), _delivered);
    expect(find.text(_notice), findsOneWidget);
    expect(find.text('Write review'), findsNothing);
  });

  testWidgets('not banned: delivered order offers Write review', (t) async {
    await _pump(t, _store(), _delivered);
    expect(find.text(_notice), findsNothing);
    expect(find.text('Write review'), findsOneWidget);
  });

  testWidgets('banned: Cancel stays visible on a paid order', (t) async {
    await _pump(t, _store(banned: true), '/orders/${SeedIds.paidOrderId}');
    expect(find.text(_notice), findsOneWidget);
    expect(find.text('Cancel order'), findsOneWidget);
  });

  testWidgets('banned: write review screen refuses', (t) async {
    await _pump(
      t,
      _store(banned: true),
      '/reviews/${SeedIds.unreviewedDeliveredItemId}',
    );
    expect(find.text(_notice), findsOneWidget);
    expect(find.text('Submit'), findsNothing);
  });

  testWidgets(
    'add card: errors land on their own fields, brand shows, save gates',
    (t) async {
      await _pump(t, _store(), '/cards/new');
      final fields = find.byType(TextField);
      final save = find.widgetWithText(FilledButton, 'Save card');
      expect(t.widget<FilledButton>(save).onPressed, isNull);
      expect(find.text('Card number is invalid'), findsNothing);

      await t.enterText(fields.at(0), '4242 4242 4242 4241');
      await t.pump();
      expect(find.text('Card number is invalid'), findsOneWidget);

      await t.enterText(fields.at(0), '4242 4242 4242 4242');
      await t.pump();
      expect(find.text('Card number is invalid'), findsNothing);
      expect(find.text('VISA'), findsOneWidget);

      await t.enterText(fields.at(1), '1');
      await t.pump();
      expect(find.text('Card has expired'), findsNothing);
      expect(find.text('Expiry month is invalid'), findsNothing);

      await t.enterText(fields.at(1), '13');
      await t.enterText(fields.at(2), '30');
      await t.pump();
      expect(find.text('Expiry month is invalid'), findsOneWidget);

      await t.enterText(fields.at(1), '12');
      await t.enterText(fields.at(3), '1');
      await t.pump();
      expect(find.text('Expiry month is invalid'), findsNothing);
      expect(find.text('CVV must be 3 or 4 digits'), findsOneWidget);
      expect(t.widget<FilledButton>(save).onPressed, isNull);

      await t.enterText(fields.at(3), '123');
      await t.pump();
      expect(t.widget<FilledButton>(save).onPressed, isNotNull);
    },
  );

  testWidgets('cards list shows expiry as MM/YY', (t) async {
    final store = _store();
    store.cards[SeedIds.customerId]![0] = store.cards[SeedIds.customerId]![0]
        .copyWith(expMonth: 3, expYear: 2030);
    await _pump(t, store, '/cards');
    expect(find.text('Expires 03/30'), findsOneWidget);
  });

  testWidgets('setDefault and delete failures show the AppException message', (
    t,
  ) async {
    await _pump(t, _store(), '/cards', failingAccount: true);
    await t.tap(find.text('Make default'));
    await t.pumpAndSettle();
    expect(find.text(const PermissionException().message), findsOneWidget);

    ScaffoldMessenger.of(t.element(find.byType(CardsScreen))).clearSnackBars();
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.delete_outline).first);
    await t.pumpAndSettle();
    expect(find.text(const PermissionException().message), findsOneWidget);
  });

  testWidgets('cancel is hidden for shipped and delivered orders', (t) async {
    await _pump(t, _store(), '/orders/${SeedIds.shippedOrderId}');
    expect(find.text('Cancel order'), findsNothing);
    await _pump(t, _store(), _delivered);
    expect(find.text('Cancel order'), findsNothing);
  });

  testWidgets('already reviewed item has no Write review, shows Reviewed', (t) async {
    await _pump(t, _store(), _delivered);
    expect(find.text('Write review'), findsOneWidget); // only the unreviewed one
    expect(find.text('Reviewed'), findsNWidgets(2));
  });

  testWidgets('banned still sees the Reviewed label', (t) async {
    await _pump(t, _store(banned: true), _delivered);
    expect(find.text('Reviewed'), findsNWidgets(2));
  });

  testWidgets('review with stars and comment is stored by the Fake', (t) async {
    final store = _store();
    await _pump(t, store, '/');
    await t.tap(find.text('open review'));
    await t.pumpAndSettle();
    await t.tap(find.byIcon(Icons.star).at(2));
    await t.pump();
    await t.enterText(find.byType(TextField), 'Great');
    await t.tap(find.text('Submit'));
    await t.pumpAndSettle();
    final r = store.reviews.where((r) => r.orderItemId == SeedIds.unreviewedDeliveredItemId);
    expect(r.length, 1);
    expect(r.first.review.comment, 'Great');
    expect(r.first.review.rating, 3);
  });

  testWidgets('Make default card updates the list', (t) async {
    final store = _store();
    await _pump(t, store, '/cards');
    expect(find.text('Make default'), findsOneWidget);
    await t.tap(find.text('Make default'));
    await t.pumpAndSettle();
    final cards = store.cards[SeedIds.customerId]!;
    expect(cards.firstWhere((c) => c.id == SeedIds.declinedCardId).isDefault, isTrue);
    expect(find.text('Default'), findsOneWidget);
    expect(find.text('Make default'), findsOneWidget);
  });

  testWidgets('saving an address from a go-opened editor lands on the list', (t) async {
    final store = _store();
    await _pump(t, store, '/addresses/new');
    final fields = find.byType(TextField);
    for (var i = 0; i < 6; i++) {
      await t.enterText(fields.at(i), i == 5 ? '1000' : 'Zed$i');
    }
    await t.tap(find.widgetWithText(FilledButton, 'Save'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(AddressesScreen), findsOneWidget);
    expect(store.addresses[SeedIds.customerId]!.length, 3);
  });

  testWidgets('saving a card from a go-opened editor lands on the list', (t) async {
    final store = _store();
    final before = store.cards[SeedIds.customerId]!.length;
    await _pump(t, store, '/cards/new');
    final fields = find.byType(TextField);
    await t.enterText(fields.at(0), '4242 4242 4242 4242');
    await t.enterText(fields.at(1), '12');
    await t.enterText(fields.at(2), '39');
    await t.enterText(fields.at(3), '123');
    await t.pump();
    await t.tap(find.widgetWithText(FilledButton, 'Save card'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.byType(CardsScreen), findsOneWidget);
    expect(store.cards[SeedIds.customerId]!.length, before + 1);
  });

  testWidgets('submitting a review from a go-opened screen falls back to orders', (t) async {
    final store = _store();
    await _pump(t, store, '/reviews/${SeedIds.unreviewedDeliveredItemId}');
    await t.tap(find.byIcon(Icons.star).at(2));
    await t.pump();
    await t.tap(find.text('Submit'));
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
    expect(find.text('ORDERS PAGE'), findsOneWidget);
  });

  testWidgets('logout lands on Login', (t) async {
    await _pump(t, _store(), '/profile');
    await t.tap(find.text('Log out'));
    await t.pumpAndSettle();
    expect(find.text('LOGIN PAGE'), findsOneWidget);
  });

  testWidgets('after submitting a review the order detail shows Reviewed, not Write review', (t) async {
    final store = _store();
    await _pump(t, store, _delivered);
    expect(find.text('Write review'), findsOneWidget);
    await t.tap(find.text('Write review'));
    await t.pumpAndSettle();
    await t.tap(find.text('Submit'));
    await t.pumpAndSettle();
    expect(find.text('ORDERS PAGE'), findsOneWidget);
    GoRouter.of(t.element(find.text('ORDERS PAGE'))).go(_delivered);
    await t.pumpAndSettle();
    expect(find.text('Write review'), findsNothing);
    expect(find.text('Reviewed'), findsNWidgets(3));
  });

  testWidgets('add card: MM/YY/CVV/number reject letters and cap length', (t) async {
    await _pump(t, _store(), '/cards/new');
    final fields = find.byType(TextField);
    for (var i = 0; i < 4; i++) {
      await t.enterText(fields.at(i), 'abc');
      expect(t.widget<TextField>(fields.at(i)).controller!.text, '');
    }
    await t.enterText(fields.at(1), '123');
    expect(t.widget<TextField>(fields.at(1)).controller!.text, '12');
    await t.enterText(fields.at(2), '2345');
    expect(t.widget<TextField>(fields.at(2)).controller!.text, '23');
    await t.enterText(fields.at(3), '12345');
    expect(t.widget<TextField>(fields.at(3)).controller!.text, '1234');
    await t.enterText(fields.at(0), '1' * 25);
    expect(t.widget<TextField>(fields.at(0)).controller!.text.length, 19);
  });
}
