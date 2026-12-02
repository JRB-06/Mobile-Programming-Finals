import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app/router.dart';
import 'app/theme.dart';
import 'data/local/local_db.dart';
import 'data/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final overrides = <Override>[];
  if (!useFakeData) {
    const url = String.fromEnvironment('SUPABASE_URL');
    const key = String.fromEnvironment('SUPABASE_ANON_KEY');
    if (url.isEmpty || key.isEmpty) {
      throw StateError(
        'SUPABASE_URL and SUPABASE_ANON_KEY are required. '
        'Run with --dart-define-from-file=env.json.',
      );
    }
    await Supabase.initialize(
      url: url,
      // ignore: deprecated_member_use, our env.json holds the legacy anon key, not a publishable one
      anonKey: key,
    );
    overrides.add(localDbProvider.overrideWithValue(await LocalDb.open()));
  }
  // Screens show their own Retry button, so failed loads surface at once instead of after Riverpod's silent backoff.
  final container = ProviderContainer(
    overrides: overrides,
    retry: (_, _) => null,
  );
  // Built now so it listens for a revoked saved session right after initialize.
  if (!useFakeData) container.read(authRepositoryProvider);
  runApp(UncontrolledProviderScope(container: container, child: const App()));
}

class App extends ConsumerWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(routerProvider);
    return MaterialApp.router(
      title: 'Los Pollos Hermanos',
      theme: lphTheme(),
      routerConfig: router,
      debugShowCheckedModeBanner: false,
    );
  }
}
