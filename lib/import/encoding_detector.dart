import 'dart:convert';
import 'dart:typed_data';

// gbk_codec 未导出 GBK 映射表，只能直接引用其内部表。
// ignore: implementation_imports
import 'package:gbk_codec/src/gbk_maps.dart' show json_gbk_to_char;

/// 文本编码。
enum TextEncoding { utf8, utf16le, utf16be, gbk }

/// 解码结果。
class DecodedText {
  const DecodedText({
    required this.text,
    required this.encoding,
    required this.bomLength,
  });

  final String text;
  final TextEncoding encoding;

  /// 被跳过的 BOM 字节数。
  final int bomLength;
}

/// 自动检测编码。
///
/// 顺序：BOM → UTF-16 启发式（大量 NUL）→ UTF-8 严格校验 → 回退 GBK。
/// GBK 放最后：GBK 字节流几乎总能「看起来像」别的编码，只能靠排除法。
TextEncoding detectEncoding(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return TextEncoding.utf8;
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return TextEncoding.utf16le;
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return TextEncoding.utf16be;
  }

  // 无 BOM 的 UTF-16：ASCII 文本会出现大量 0x00
  final probe = bytes.length > 4096 ? bytes.sublist(0, 4096) : bytes;
  var evenNul = 0;
  var oddNul = 0;
  for (var i = 0; i + 1 < probe.length; i += 2) {
    if (probe[i] == 0x00) evenNul++;
    if (probe[i + 1] == 0x00) oddNul++;
  }
  final pairs = probe.length ~/ 2;
  if (pairs > 0) {
    if (oddNul / pairs > 0.30 && evenNul / pairs < 0.05) {
      return TextEncoding.utf16le;
    }
    if (evenNul / pairs > 0.30 && oddNul / pairs < 0.05) {
      return TextEncoding.utf16be;
    }
  }

  // UTF-8 严格校验：任何非法序列都会抛。
  // 探针固定切在 4096 字节处，可能正好切在一个多字节汉字中间，
  // 直接校验会把正常的 UTF-8 大书误判成 GBK（随后解码既乱码又极慢）。
  // 先把探针收回到完整的 UTF-8 字符边界。
  final safe = _utf8SafeCut(bytes, probe.length);
  if (safe > 0) {
    try {
      utf8.decode(Uint8List.sublistView(bytes, 0, safe), allowMalformed: false);
      return TextEncoding.utf8;
    } on FormatException {
      // 落到 GBK 回退
    }
  }
  return TextEncoding.gbk;
}

/// 返回不超过 [cut] 的最大 UTF-8 字符边界（假定前面是合法 UTF-8）。
int _utf8SafeCut(Uint8List bytes, int cut) {
  if (cut >= bytes.length) return bytes.length;
  var i = cut;
  var cont = 0;
  while (i > 0 && cont < 4 && (bytes[i - 1] & 0xC0) == 0x80) {
    i--;
    cont++;
  }
  if (i == 0) return 0;
  final lead = bytes[i - 1];
  int need = 1;
  if (lead >= 0xF0) {
    need = 4;
  } else if (lead >= 0xE0) {
    need = 3;
  } else if (lead >= 0xC0) {
    need = 2;
  }
  if (cont >= need - 1) return cut;
  return i - 1;
}

Map<int, String>? _gbkTable;

Map<int, String> _gbkMap() {
  final cached = _gbkTable;
  if (cached != null) return cached;
  final map = <int, String>{};
  json_gbk_to_char.forEach((key, value) {
    map[int.parse(key, radix: 16)] = value;
  });
  return _gbkTable = map;
}

/// 快速 GBK 解码。
///
/// gbk_codec 自带的 `gbk_bytes.decode` 逐字 `ret += char`（字符串反复拼接，
/// O(n²)）：四十多万字节就要近半分钟，几 MB 的整本小说会直接卡死导入。
/// 这里用同一张码表 + StringBuffer 一次过，几十毫秒级。
String _decodeGbk(Uint8List bytes) {
  final table = _gbkMap();
  final out = StringBuffer();
  var i = 0;
  while (i < bytes.length) {
    final b = bytes[i++];
    if (b < 0x80) {
      out.writeCharCode(b);
      continue;
    }
    if (b == 0x80) {
      out.writeCharCode(0x20AC); // GBK 0x80 → €
      continue;
    }
    if (i >= bytes.length) {
      out.writeCharCode(0xFFFD);
      break;
    }
    final trail = bytes[i++];
    final ch = table[(b << 8) | trail];
    if (ch != null) {
      out.write(ch);
    } else {
      out.writeCharCode(0xFFFD);
    }
  }
  return out.toString();
}

/// 按检测结果解码。
DecodedText decodeText(Uint8List bytes) {
  final encoding = detectEncoding(bytes);
  switch (encoding) {
    case TextEncoding.utf8:
      final bom = bytes.length >= 3 &&
              bytes[0] == 0xEF &&
              bytes[1] == 0xBB &&
              bytes[2] == 0xBF
          ? 3
          : 0;
      return DecodedText(
        text: utf8.decode(bytes.sublist(bom), allowMalformed: true),
        encoding: encoding,
        bomLength: bom,
      );

    case TextEncoding.utf16le:
      final bom =
          bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE ? 2 : 0;
      final data = bytes.sublist(bom);
      final units = Uint16List(data.length ~/ 2);
      for (var i = 0; i < units.length; i++) {
        units[i] = data[i * 2] | (data[i * 2 + 1] << 8);
      }
      return DecodedText(
        text: String.fromCharCodes(units),
        encoding: encoding,
        bomLength: bom,
      );

    case TextEncoding.utf16be:
      final bom =
          bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF ? 2 : 0;
      final data = bytes.sublist(bom);
      final units = Uint16List(data.length ~/ 2);
      for (var i = 0; i < units.length; i++) {
        units[i] = (data[i * 2] << 8) | data[i * 2 + 1];
      }
      return DecodedText(
        text: String.fromCharCodes(units),
        encoding: encoding,
        bomLength: bom,
      );

    case TextEncoding.gbk:
      return DecodedText(
        text: _decodeGbk(bytes),
        encoding: encoding,
        bomLength: 0,
      );
  }
}
