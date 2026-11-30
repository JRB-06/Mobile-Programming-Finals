import 'package:flutter_test/flutter_test.dart';

import '../../tool/seed_csv.dart';

void main() {
  test('seedOrderId is a stable v5 uuid per order_ref', () {
    expect(seedOrderId('ORD-001'), seedOrderId('ORD-001'));
    expect(seedOrderId('ORD-001'), isNot(seedOrderId('ORD-002')));
    expect(
      seedOrderId('ORD-001'),
      matches(
        RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-5[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
        ),
      ),
    );
  });

  test('variantKey ignores purity formatting', () {
    expect(variantKey('A', '70', '100ml'), variantKey('A', '70.0', '100ml'));
    expect(variantKey('A', 99.1, '100ml'), variantKey('A', '99.10', '100ml'));
    expect(
      variantKey('A', '70.0', '100ml'),
      isNot(variantKey('B', '70.0', '100ml')),
    );
    expect(
      variantKey('A', '70.0', '100ml'),
      isNot(variantKey('A', '70.0', '50ml')),
    );
  });
}
