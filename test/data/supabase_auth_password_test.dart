import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/local/local_db.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_auth_repository.dart';
import 'package:mocktail/mocktail.dart';
import 'package:sqflite/sqflite.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class _MockDatabase extends Mock implements Database {}

void main() {
  // The URL is unreachable: a network call would throw OfflineException instead.
  final repo = SupabaseAuthRepository(
    SupabaseClient('http://localhost:1', 'anon'),
    LocalDb(_MockDatabase()),
  );

  tearDownAll(repo.dispose);

  for (final p in ['short', 'nodigitshere']) {
    test('signUp rejects "$p" without a network call', () {
      expect(
        repo.signUp(fullName: 'A', email: 'a@pollos.test', password: p),
        throwsA(isA<WeakPasswordException>()),
      );
    });

    test('updatePassword rejects "$p" without a network call', () {
      expect(repo.updatePassword(p), throwsA(isA<WeakPasswordException>()));
    });
  }
}
