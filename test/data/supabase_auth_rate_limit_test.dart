import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockDatabase extends Mock implements Database {}

void main() {
  // Every request gets this answer, so no network call leaves the test.
  for (final code in [
    'over_email_send_rate_limit',
    'over_request_rate_limit',
  ]) {
    test('$code maps to RateLimitedException', () async {
      final answer = http.Response(
        jsonEncode({'code': code, 'msg': 'slow down'}),
        429,
        headers: {
          'content-type': 'application/json',
          'x-supabase-api-version': '2024-01-01',
        },
      );
      final client = SupabaseClient(
        'http://localhost:1',
        'anon',
        httpClient: MockClient((_) async => answer),
        // PKCE would need async storage, which this test does not set up.
        authOptions: const AuthClientOptions(
          authFlowType: AuthFlowType.implicit,
        ),
      );
      final repo = SupabaseAuthRepository(client, LocalDb(_MockDatabase()));
      addTearDown(repo.dispose);
      await expectLater(
        repo.resendConfirmation('a@pollos.test'),
        throwsA(isA<RateLimitedException>()),
      );
    });
  }
}
