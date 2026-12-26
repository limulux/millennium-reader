import 'dart:typed_data';

/// Reads dimensions without allocating a decoded bitmap. Unknown formats return (0, 0).
(int, int) imageHeaderSize(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  bool tag(int offset, String value) =>
      offset + value.length <= bytes.length &&
      List.generate(
              value.length, (i) => bytes[offset + i] == value.codeUnitAt(i))
          .every((v) => v);
  if (bytes.length >= 24 &&
      bytes[0] == 0x89 &&
      tag(1, 'PNG\r\n\x1a\n') &&
      tag(12, 'IHDR')) {
    return (data.getUint32(16), data.getUint32(20));
  }
  if (bytes.length >= 10 && (tag(0, 'GIF87a') || tag(0, 'GIF89a'))) {
    return (data.getUint16(6, Endian.little), data.getUint16(8, Endian.little));
  }
  if (bytes.length >= 30 && tag(0, 'RIFF') && tag(8, 'WEBP')) {
    if (tag(12, 'VP8X')) {
      int u24(int p) => bytes[p] | bytes[p + 1] << 8 | bytes[p + 2] << 16;
      return (1 + u24(24), 1 + u24(27));
    }
    if (tag(12, 'VP8 ') &&
        bytes[23] == 0x9d &&
        bytes[24] == 0x01 &&
        bytes[25] == 0x2a) {
      return (
        data.getUint16(26, Endian.little) & 0x3fff,
        data.getUint16(28, Endian.little) & 0x3fff
      );
    }
    if (tag(12, 'VP8L') && bytes[20] == 0x2f) {
      final bits = data.getUint32(21, Endian.little);
      return ((bits & 0x3fff) + 1, ((bits >> 14) & 0x3fff) + 1);
    }
  }
  if (bytes.length >= 4 && bytes[0] == 0xff && bytes[1] == 0xd8) {
    var p = 2;
    while (p + 3 < bytes.length) {
      if (bytes[p++] != 0xff) break;
      while (p < bytes.length && bytes[p] == 0xff) {
        p++;
      }
      if (p >= bytes.length) break;
      final marker = bytes[p++];
      if (marker == 0xd9 || marker == 0xda) break;
      if (marker == 0x01 || (marker >= 0xd0 && marker <= 0xd8)) continue;
      if (p + 2 > bytes.length) break;
      final length = data.getUint16(p);
      if (length < 2 || p + length > bytes.length) break;
      if (length >= 7 &&
          marker >= 0xc0 &&
          marker <= 0xcf &&
          marker != 0xc4 &&
          marker != 0xc8 &&
          marker != 0xcc) {
        return (data.getUint16(p + 5), data.getUint16(p + 3));
      }
      p += length;
    }
  }
  return (0, 0);
}
