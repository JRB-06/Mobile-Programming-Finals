import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:los_pollos_hermanos/main.dart' as app;
import 'package:supabase_flutter/supabase_flutter.dart';

/// Runs against the live Supabase project with the seeded test accounts.
/// Each run places one order for customer@pollos.test.
///
///   flutter test integration_test/app_flow_test.dart -d <device> \
///     --dart-define-from-file=env.json
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  Future<void> pumpUntil(WidgetTester t, Finder f, {int seconds = 20}) async {
    final end = DateTime.now().add(Duration(seconds: seconds));
    while (DateTime.now().isBefore(end)) {
      await t.pump(const Duration(milliseconds: 250));
      if (f.evaluate().isNotEmpty) return;
    }
    throw TestFailure('Timed out waiting for ${f.describeMatch(Plurality.one)}');
  }

  Future<void> tapText(WidgetTester t, String text, {int seconds = 20}) async {
    final f = find.text(text).hitTestable();
    await pumpUntil(t, f, seconds: seconds);
    await t.tap(f.first);
    await t.pump(const Duration(milliseconds: 500));
  }

  Future<void> login(WidgetTester t, String email) async {
    await pumpUntil(t, find.text('Log in'));
    await t.enterText(find.byType(TextField).at(0), email);
    await t.enterText(find.byType(TextField).at(1), 'Password123');
    await t.testTextInput.receiveAction(TextInputAction.done);
    await t.pump();
    await t.tap(find.text('Log in'));
  }

  testWidgets('customer shops, admin fulfils', (t) async {
    await app.main();
    await Supabase.instance.client.auth.signOut();
    await t.pump(const Duration(seconds: 2));

    // Customer
    await login(t, 'customer@pollos.test');
    await tapText(t, 'Mike E.');
    await tapText(t, 'Blue Sky Cough Relief');
    // Bug 1: no option chosen yet must not read "Out of stock".
    await pumpUntil(t, find.text('Select an option'));
    expect(find.text('Out of stock'), findsNothing);
    await t.tap(find.textContaining('99.1%').first);
    await pumpUntil(t, find.text('Add to cart'));
    await t.tap(find.text('Add to cart'));
    await pumpUntil(t, find.text('Added to cart'));
    await t.tap(find.byTooltip('Cart').first);
    await pumpUntil(t, find.text('Checkout').hitTestable());
    await tapText(t, 'Checkout');
    await tapText(t, 'Place order');
    await pumpUntil(t, find.text('Order placed!'));
    await tapText(t, 'View order');
    await pumpUntil(t, find.textContaining('Order #'));
    // Bug 2: a Paid order has no review badge.
    expect(find.textContaining('Reviewed'), findsNothing);
    await tapText(t, 'Profile');
    await tapText(t, 'Log out');

    // Admin
    await login(t, 'admin@pollos.test');
    await pumpUntil(t, find.text('Dashboard').hitTestable());
    await tapText(t, 'Orders');
    await pumpUntil(t, find.byType(ListTile));
    await t.tap(find.byType(ListTile).first);
    await pumpUntil(t, find.text('Mark as packed'));
    for (final step in ['packed', 'shipped', 'delivered']) {
      await tapText(t, 'Mark as $step');
      await pumpUntil(t, find.text('Status: ${step[0].toUpperCase()}${step.substring(1)}'));
    }
    // Bug 4: admin sees where the order goes.
    expect(find.textContaining('Ship to:'), findsOneWidget);
    // Bug 3: the dashboard shows the delivered revenue without a restart.
    await tapText(t, 'Dashboard');
    await pumpUntil(t, find.text('Revenue'));
    expect(find.text('from delivered orders'), findsOneWidget);
  });
}
