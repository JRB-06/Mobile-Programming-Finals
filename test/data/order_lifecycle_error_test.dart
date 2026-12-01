import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_order_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  AppException? map(String m) =>
      orderLifecycleError(PostgrestException(message: m));

  test('lifecycle messages map to AppExceptions', () {
    expect(map('INVALID_TRANSITION'), isA<InvalidTransitionException>());
    expect(map('BANNED'), isA<BannedException>());
    expect(
      map('INVALID_RATING'),
      isA<ValidationException>().having((e) => e.field, 'field', 'rating'),
    );
    expect(
      map('INVALID_COMMENT'),
      isA<ValidationException>().having((e) => e.field, 'field', 'comment'),
    );
    expect(map('ALREADY_REVIEWED'), isA<AlreadyReviewedException>());
    expect(map('NOT_ADMIN'), isNull);
    expect(map('something else'), isNull);
  });

  test('codes match exactly, not by prefix', () {
    expect(map('INVALID_TRANSITION_X'), isNull);
  });
}
