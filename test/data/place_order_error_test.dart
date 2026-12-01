import 'package:flutter_test/flutter_test.dart';
import 'package:los_pollos_hermanos/core/app_exception.dart';
import 'package:los_pollos_hermanos/data/supabase/supabase_checkout_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  AppException? map(String m) =>
      placeOrderError(PostgrestException(message: m));

  test('place_order messages map to AppExceptions', () {
    expect(map('BANNED'), isA<BannedException>());
    expect(map('CARD_DECLINED'), isA<CardDeclinedException>());
    expect(map('EMPTY_CART'), isA<ValidationException>());
    expect(map('INVALID_ITEMS'), isA<ValidationException>());
    expect(
      map('OUT_OF_STOCK:abc'),
      isA<OutOfStockException>().having((e) => e.variantId, 'id', 'abc'),
    );
    expect(
      map('UNAVAILABLE:xyz'),
      isA<UnavailableException>().having((e) => e.variantId, 'id', 'xyz'),
    );
    expect(map('something else'), isNull);
  });

  test('codes match exactly, not by prefix', () {
    expect(map('BANNED_X'), isNull);
    expect(map('CARD_DECLINED2'), isNull);
    expect(map('OUT_OF_STOCK'), isNull);
    expect(map('EMPTY_CARTS'), isNull);
  });

  test('address and card ownership map to field errors', () {
    expect(
      map('ADDRESS_NOT_YOURS'),
      isA<ValidationException>().having((e) => e.field, 'field', 'address'),
    );
    expect(
      map('CARD_NOT_YOURS'),
      isA<ValidationException>().having((e) => e.field, 'field', 'card'),
    );
  });

  test('a 42501 with other text is not ours', () {
    expect(
      placeOrderError(
        PostgrestException(message: 'permission denied', code: '42501'),
      ),
      isNull,
    );
    expect(
      placeOrderError(
        PostgrestException(message: 'ORDER_NOT_YOURS', code: '42501'),
      ),
      isNull,
    );
  });
}
