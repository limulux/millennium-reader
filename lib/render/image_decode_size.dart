import 'dart:math' as math;

/// Bounds decoded bitmap memory while retaining the source aspect ratio.
(int, int) boundedImageSize(
    double width, double height, int maxWidth, int maxHeight,
    {int maxPixels = 3000000}) {
  if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
    return (1, 1);
  }
  final scale = math.min(
      1.0,
      math.min(
          maxWidth / width,
          math.min(
              maxHeight / height, math.sqrt(maxPixels / (width * height)))));
  return (
    math.max(1, (width * scale).floor()),
    math.max(1, (height * scale).floor())
  );
}
