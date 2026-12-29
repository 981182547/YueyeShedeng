import 'dart:typed_data';

import 'package:image/image.dart' as img;

// Crop the visible phone preview, then copy RGB only. No EXIF, GPS or thumbnails.
Uint8List encodeWallpaper((Uint8List, double, double, double) input) {
  final decoded = img.decodeImage(input.$1);
  if (decoded == null) throw const FormatException('image');
  final photo = img.bakeOrientation(decoded);
  final aspect = 854 / 480;
  final w =
      ((photo.width / photo.height > aspect
                  ? photo.height * aspect
                  : photo.width) /
              input.$4)
          .round()
          .clamp(1, photo.width);
  final h = (w / aspect).round().clamp(1, photo.height);
  final rect = img.copyCrop(
    photo,
    x: ((photo.width - w) * input.$2).round(),
    y: ((photo.height - h) * input.$3).round(),
    width: w,
    height: h,
  );
  final small = img.copyResize(
    rect,
    width: 854,
    height: 480,
    interpolation: img.Interpolation.linear,
  );
  final pixels = img.Image(width: 854, height: 480);
  img.compositeImage(pixels, small);
  for (final quality in [88, 80, 70, 58, 45, 35]) {
    final bytes = img.encodeJpg(
      pixels,
      quality: quality,
      chroma: img.JpegChroma.yuv420,
    );
    if (bytes.length <= 196608) return bytes;
  }
  throw const FormatException('size');
}
