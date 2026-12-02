import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:los_pollos_hermanos/app/common.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/fake/fake_auth_repository.dart';
import 'package:los_pollos_hermanos/data/fake/fake_store.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/app/router.dart';
import 'package:los_pollos_hermanos/data/fake/fake_seed.dart';
import 'package:los_pollos_hermanos/features/auth/auth_screens.dart';

class _BadUpdate extends FakeAuthRepository {
  _BadUpdate(super.store);
  @override
  Future<void> updatePassword(String p) async => throw StateError('x');
}

class _Auth extends FakeAuthRepository {
  _Auth(super.store, {this.googleError, this.resendError});
  final Object? googleError;
  final Object? resendError;
  final resent = <String>[];

  @override
  Future<void> signInWithGoogle() async {
    if (googleError != null) throw googleError!;
  }

  @override
  Future<void> resendConfirmation(String email) async {
    resent.add(email);
    if (resendError != null) throw resendError!;
  }
}

Future<_Auth> _pump(
  WidgetTester t,
  String location, {
  Object? googleError,
  Object? resendError,
}) async {
  final auth = _Auth(
    FakeStore.seeded(),
    googleError: googleError,
    resendError: resendError,
  );
  final router = GoRouter(
    initialLocation: location,
    routes: [
      GoRoute(path: '/auth/login', builder: (_, _) => const LoginScreen()),
      GoRoute(
        path: '/auth/check-email',
        builder: (_, _) => const CheckEmailScreen(),
      ),
    ],
  );
  await t.pumpWidget(
    ProviderScope(
      overrides: [authRepositoryProvider.overrideWithValue(auth)],
      child: MaterialApp.router(routerConfig: router),
    ),
  );
  await t.pumpAndSettle();
  return auth;
}

Future<void> _login(WidgetTester t) async {
  await t.enterText(
    find.widgetWithText(TextField, 'Email'),
    FakeAuthRepository.unconfirmedEmail,
  );
  await t.enterText(find.widgetWithText(TextField, 'Password'), 'Password123');
  await t.tap(find.text('Log in'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('unconfirmed login shows message and resends for entered email', (
    t,
  ) async {
    final auth = await _pump(t, '/auth/login');
    expect(find.text('Resend email'), findsNothing);
    await _login(t);
    expect(
      find.text(const EmailNotConfirmedException().message),
      findsOneWidget,
    );
    await t.tap(find.text('Resend email'));
    await t.pumpAndSettle();
    expect(auth.resent, [FakeAuthRepository.unconfirmedEmail]);
    expect(find.text('Confirmation email sent.'), findsOneWidget);
  });

  testWidgets('resend failure shows the error', (t) async {
    await _pump(t, '/auth/login', resendError: const RateLimitedException());
    await _login(t);
    await t.tap(find.text('Resend email'));
    await t.pumpAndSettle();
    expect(find.text(const RateLimitedException().message), findsOneWidget);
  });

  testWidgets('google: AppException shows its message', (t) async {
    await _pump(t, '/auth/login', googleError: const OfflineException());
    await t.tap(find.text('Continue with Google'));
    await t.pumpAndSettle();
    expect(find.text(const OfflineException().message), findsOneWidget);
  });

  testWidgets('google: other errors show a generic message', (t) async {
    await _pump(t, '/auth/login', googleError: StateError('x'));
    await t.tap(find.text('Continue with Google'));
    await t.pumpAndSettle();
    expect(
      find.text('Something went wrong. Please try again.'),
      findsOneWidget,
    );
  });

  testWidgets('check-email resends to the passed email with feedback', (
    t,
  ) async {
    final auth = await _pump(t, '/auth/check-email?email=a%40b.test');
    expect(find.textContaining('a@b.test'), findsOneWidget);
    await t.tap(find.text('Resend email'));
    await t.pumpAndSettle();
    expect(auth.resent, ['a@b.test']);
    expect(find.text('Confirmation email sent.'), findsOneWidget);
  });

  testWidgets('check-email shows resend errors', (t) async {
    await _pump(
      t,
      '/auth/check-email?email=a%40b.test',
      resendError: const RateLimitedException(),
    );
    await t.tap(find.text('Resend email'));
    await t.pumpAndSettle();
    expect(find.text(const RateLimitedException().message), findsOneWidget);
  });

  testWidgets('check-email without an email hides resend, no fallback', (
    t,
  ) async {
    await _pump(t, '/auth/check-email');
    expect(find.text('Resend email'), findsNothing);
    expect(find.textContaining('lospollos'), findsNothing);
  });

  testWidgets('auth form is width-constrained on a tablet', (t) async {
    t.view.physicalSize = const Size(800, 1280);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await _pump(t, '/auth/login');
    expect(find.byType(MaxWidth), findsOneWidget);
    expect(
      t.getSize(find.byType(TextField).first).width,
      lessThanOrEqualTo(600),
    );
  });

  testWidgets('set-new-password shows a generic message on a non-AppException',
      (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          authRepositoryProvider.overrideWithValue(
            _BadUpdate(FakeStore.seeded()),
          ),
        ],
        child: const MaterialApp(home: SetNewPasswordScreen()),
      ),
    );
    await t.enterText(find.widgetWithText(TextField, 'New password'), 'Password123');
    await t.enterText(find.widgetWithText(TextField, 'Confirm password'), 'Password123');
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(find.text('Something went wrong. Please try again.'), findsOneWidget);
  });

  testWidgets('seeded customer logs in through the real router and lands on /home',
      (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [useFakeDataProvider.overrideWithValue(true)],
        child: Consumer(
          builder: (c, ref, _) =>
              MaterialApp.router(routerConfig: ref.watch(routerProvider)),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).first, SeedIds.customerEmail);
    await t.enterText(find.byType(TextField).last, SeedIds.password);
    await t.tap(find.text('Log in'));
    await t.pumpAndSettle();
    final router = ProviderScope.containerOf(t.element(find.byType(MaterialApp))).read(routerProvider);
    expect(router.state.uri.path, '/home');
  });
}
