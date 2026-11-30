import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

/// JPEG bytes of [bytes] with the longest side at most [maxSide] (never enlarged); null if undecodable.
/// Top-level so Isolate.run can call it.
Uint8List? resizedJpeg(Uint8List bytes, {int maxSide = 1280}) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return null;
  var image = img.bakeOrientation(decoded)
    ..exif = img.ExifData(); // drops GPS and camera data
  final longest = image.width > image.height ? image.width : image.height;
  if (longest > maxSide) {
    image = img.copyResize(
      image,
      width: image.width >= image.height ? maxSide : null,
      height: image.height > image.width ? maxSide : null,
    );
  }
  return img.encodeJpg(image, quality: 85);
}

/// [resizedJpeg] of [file], decoded off the UI isolate.
Future<Uint8List?> resizeFile(File file) async {
  final bytes = await file.readAsBytes();
  return Isolate.run(() => resizedJpeg(bytes));
}
