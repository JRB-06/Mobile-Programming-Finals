import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import '../../tool/seed_csv.dart';

void main() {
  test('parses docs/mock-data/products.csv', () {
    final rows = parseCsv(
      File('docs/mock-data/products.csv').readAsStringSync(),
    );

    final vitamin = rows.firstWhere(
      (r) => r['name'] == 'Crystal Clear Vitamin C',
    );
    expect(vitamin['description'], 'Chewable tablets, citrus flavor');

    final blueSky = rows.firstWhere(
      (r) => r['name'] == 'Blue Sky Cough Relief',
    );
    expect(blueSky['image_urls']!.split('|'), hasLength(2));
  });

  test('unescapes doubled quotes inside quoted fields', () {
    expect(parseCsv('a,b\n"say ""hi""",x\n'), [
      {'a': 'say "hi"', 'b': 'x'},
    ]);
  });

  test('handles CRLF, trailing newline and blank lines', () {
    expect(parseCsv('a,b\r\n1,2\r\n\r\n3,4\r\n'), [
      {'a': '1', 'b': '2'},
      {'a': '3', 'b': '4'},
    ]);
  });

  test(
    'throws FormatException naming the 1-based line on field count mismatch',
    () {
      expect(
        () => parseCsv('a,b\n1,2\n3\n'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Line 3'),
          ),
        ),
      );
    },
  );
}
