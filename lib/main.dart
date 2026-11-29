import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:supabase_flutter/supabase_flutter.dart';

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
  final container = ProviderContainer(overrides: overrides);
  // Built now so it listens for a revoked saved session right after initialize.
  if (!useFakeData) container.read(authRepositoryProvider);
  runApp(UncontrolledProviderScope(container: container, child: const App()));
}

class App extends StatelessWidget {
  const App({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Los Pollos Hermanos',
      home: const Scaffold(body: Center(child: Text('Los Pollos Hermanos'))),
    );
  }
}
