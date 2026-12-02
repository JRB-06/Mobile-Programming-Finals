import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/data/providers.dart';
import 'package:los_pollos_hermanos/features/auth/auth_screens.dart';
import 'package:los_pollos_hermanos/main.dart';

void main() {
  testWidgets('signed-out app boots to the Login screen on Fakes', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [useFakeDataProvider.overrideWithValue(true)],
        child: const App(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(LoginScreen), findsOneWidget);
  });
}
