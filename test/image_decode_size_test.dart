import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/render/image_decode_size.dart';

void main() {
  test('超大及长条图片限制像素和边长', () {
    final (w, h) = boundedImageSize(12000, 18000, 1080, 2400);
    expect(w, lessThanOrEqualTo(1080));
    expect(h, lessThanOrEqualTo(2400));
    expect(w * h, lessThanOrEqualTo(3000000));
    final (thinW, thinH) = boundedImageSize(500, 50000, 1080, 2400);
    expect(thinW, lessThanOrEqualTo(24));
    expect(thinH, lessThanOrEqualTo(2400));
    expect(boundedImageSize(100, 150, 1080, 2400), (100, 150));
  });
}
