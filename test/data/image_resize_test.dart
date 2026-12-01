import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:los_pollos_hermanos/data/supabase/image_resize.dart';

void main() {
  (int, int) sizeOf(List<int> jpg) {
    final i = img.decodeJpg(Uint8List.fromList(jpg))!;
    return (i.width, i.height);
  }

  test('a 2000x1000 image shrinks to 1280x640', () {
    final out = resizedJpeg(
      img.encodeJpg(img.Image(width: 2000, height: 1000)),
    );
    expect(sizeOf(out!), (1280, 640));
  });

  test('a tall image is limited on its height', () {
    final out = resizedJpeg(
      img.encodeJpg(img.Image(width: 1000, height: 2000)),
    );
    expect(sizeOf(out!), (640, 1280));
  });

  test('a 600x400 image keeps its size', () {
    final out = resizedJpeg(img.encodeJpg(img.Image(width: 600, height: 400)));
    expect(sizeOf(out!), (600, 400));
  });

  test('bytes that are not an image give null', () {
    expect(resizedJpeg(Uint8List.fromList([1, 2, 3, 4])), isNull);
  });

  test('EXIF and GPS data do not survive', () {
    final src = img.Image(width: 64, height: 64);
    src.exif.imageIfd.make = 'Camera';
    src.exif.gpsIfd.gpsLatitude = 12.5;
    final withExif = img.encodeJpg(src);
    expect(img.decodeJpg(withExif)!.exif.isEmpty, isFalse);

    final out = img.decodeJpg(resizedJpeg(withExif)!)!;
    expect(out.exif.isEmpty, isTrue);
    expect(out.exif.gpsIfd.isEmpty, isTrue);
  });
}
