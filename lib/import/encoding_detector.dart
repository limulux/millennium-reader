import 'dart:convert';
import 'dart:typed_data';

// gbk_codec 未导出 GBK 映射表，只能直接引用其内部表。
// ignore: implementation_imports
import 'package:gbk_codec/src/gbk_maps.dart' show json_gbk_to_char;

/// 文本编码。
enum TextEncoding { utf8, utf16le, utf16be, gbk, cp1251, cp1252 }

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
/// 与 [decodeText] 使用同一套判定，返回值就是解码时实际采用的编码。
TextEncoding detectEncoding(Uint8List bytes) => _decode(bytes).encoding;

/// 按检测结果解码。
///
/// 判定顺序：
///   1. BOM（UTF-8 / UTF-16LE / UTF-16BE）；
///   2. 无 BOM 的 UTF-16：文本里出现 0x00（ASCII 换行、数字的高字节），
///      把探针分别按 LE / BE 解成 UTF-16 码元，按「像不像正常文字」打分；
///      纯 UTF-8 / GBK 文本不含 0x00，不会误入这一支；
///   3. UTF-8 严格校验 —— 校验**整份文件**（以前只校验前 4096 字节探针，
///      前 4KB 是纯 ASCII、后面是 GBK 的文件会被误判成 UTF-8 解出乱码）；
///   4. 少量坏字节的 UTF-8 抢救：整份文件严格校验失败，但合法多字节序列
///      远多于坏字节（例如下载/剪藏时截断了一个汉字），仍按 UTF-8 解码，
///      只在坏字节处出现 U+FFFD；否则（正常的 GBK 文本里坏字节占 55% 以上）
///      才回退 GBK；
///   5. GBK（GB18030 四字节序列整体跳过一个 U+FFFD，不把后两字节再拆坏）。
DecodedText decodeText(Uint8List bytes) => _decode(bytes);

DecodedText _decode(Uint8List bytes) {
  // 1) BOM
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return DecodedText(
      text: utf8.decode(Uint8List.sublistView(bytes, 3), allowMalformed: true),
      encoding: TextEncoding.utf8,
      bomLength: 3,
    );
  }
  if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
    return _decodeUtf16(bytes, le: true, bom: 2);
  }
  if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
    return _decodeUtf16(bytes, le: false, bom: 2);
  }

  // 2) 无 BOM 的 UTF-16
  final bareUtf16 = _guessUtf16WithoutBom(bytes);
  if (bareUtf16 != null) {
    return _decodeUtf16(bytes, le: bareUtf16 == TextEncoding.utf16le, bom: 0);
  }

  // 3) UTF-8 严格校验：整份文件
  try {
    return DecodedText(
      text: utf8.decode(bytes, allowMalformed: false),
      encoding: TextEncoding.utf8,
      bomLength: 0,
    );
  } on FormatException {
    // 落到第 4/5 步
  }

  // 4) 零星坏字节的 UTF-8
  if (_looksLikeMostlyUtf8(bytes)) {
    return DecodedText(
      text: utf8.decode(bytes, allowMalformed: true),
      encoding: TextEncoding.utf8,
      bomLength: 0,
    );
  }

  // 5) GBK 回退
  return DecodedText(
    text: decodeGbk(bytes),
    encoding: TextEncoding.gbk,
    bomLength: 0,
  );
}

DecodedText _decodeUtf16(Uint8List bytes, {required bool le, required int bom}) {
  final data = Uint8List.sublistView(bytes, bom);
  final units = Uint16List(data.length ~/ 2);
  for (var i = 0; i < units.length; i++) {
    units[i] = le
        ? (data[i * 2] | (data[i * 2 + 1] << 8))
        : ((data[i * 2] << 8) | data[i * 2 + 1]);
  }
  return DecodedText(
    text: String.fromCharCodes(units),
    encoding: le ? TextEncoding.utf16le : TextEncoding.utf16be,
    bomLength: bom,
  );
}

/// 无 BOM 的 UTF-16 判定。
///
/// 以前只认「30% 以上的码元带 0x00」的纯 ASCII 型 UTF-16；中文为主、
/// 只有换行和数字是 ASCII 的 UTF-16（例如「第1章…」每行只贡献一两个 0x00，
/// 占比不到 5%）会被漏掉，落到 GBK 解成乱码。
/// 现在只要探针里出现 0x00，就把探针按 LE / BE 两种字节序解成 UTF-16 码元，
/// 统计「像正常文字」的码元占比（汉字、全角标点、假名、拉丁字母、常用标点）。
/// 真正的 UTF-16 文本得分接近 1；GBK / UTF-8 字节流按 UTF-16 读出来是谚文
/// 或其它冷门码位，得分很低。两种字节序得分打平时（纯 ASCII 的 UTF-16，
/// 两种读法都是「汉字」），按 0x00 落在奇数位还是偶数位决定。
TextEncoding? _guessUtf16WithoutBom(Uint8List bytes) {
  final n = bytes.length > 4096 ? 4096 : bytes.length;
  final len = n & ~1; // 偶数
  if (len < 4) return null;
  var evenNul = 0;
  var oddNul = 0;
  for (var i = 0; i < len; i += 2) {
    if (bytes[i] == 0) evenNul++;
    if (bytes[i + 1] == 0) oddNul++;
  }
  if (evenNul + oddNul == 0) return null;

  // 旧规则先判：ASCII 占比高的 UTF-16 一眼就能看出来
  final pairs = len ~/ 2;
  if (oddNul / pairs > 0.30 && evenNul / pairs < 0.05) {
    return TextEncoding.utf16le;
  }
  if (evenNul / pairs > 0.30 && oddNul / pairs < 0.05) {
    return TextEncoding.utf16be;
  }

  final le = _utf16Plausibility(bytes, len, true);
  final be = _utf16Plausibility(bytes, len, false);
  if (le >= 0.9 && le > be + 0.02) return TextEncoding.utf16le;
  if (be >= 0.9 && be > le + 0.02) return TextEncoding.utf16be;
  if (le >= 0.9 || be >= 0.9) {
    // 打平：看 0x00 的分布（LE 的 ASCII 字符 0x00 在高字节=奇数位）
    if (oddNul > evenNul * 4) return TextEncoding.utf16le;
    if (evenNul > oddNul * 4) return TextEncoding.utf16be;
  }
  return null;
}

double _utf16Plausibility(Uint8List bytes, int len, bool le) {
  var good = 0;
  var total = 0;
  var i = 0;
  while (i + 1 < len) {
    final u = le
        ? (bytes[i] | (bytes[i + 1] << 8))
        : ((bytes[i] << 8) | bytes[i + 1]);
    i += 2;
    total++;
    if (u >= 0xD800 && u <= 0xDBFF) {
      // 代理对：后面紧跟低位代理算两个好码元
      if (i + 1 < len) {
        final lo = le
            ? (bytes[i] | (bytes[i + 1] << 8))
            : ((bytes[i] << 8) | bytes[i + 1]);
        if (lo >= 0xDC00 && lo <= 0xDFFF) {
          i += 2;
          total++;
          good += 2;
        }
      }
      continue;
    }
    if (u >= 0xDC00 && u <= 0xDFFF) continue;
    if (_isPlausibleUnit(u)) good++;
  }
  return total == 0 ? 0 : good / total;
}

bool _isPlausibleUnit(int u) {
  if (u == 0x09 || u == 0x0A || u == 0x0D) return true;
  if (u >= 0x20 && u <= 0x7E) return true; // ASCII 可打印
  if (u >= 0xA0 && u <= 0xFF) return true; // 拉丁补充
  if (u >= 0x2000 && u <= 0x206F) return true; // 通用标点（—…“”‘’•）
  if (u >= 0x3000 && u <= 0x303F) return true; // 中文标点
  if (u >= 0x3040 && u <= 0x30FF) return true; // 假名
  if (u >= 0x3400 && u <= 0x4DBF) return true; // 扩展 A
  if (u >= 0x4E00 && u <= 0x9FFF) return true; // 基本汉字
  if (u >= 0xF900 && u <= 0xFAFF) return true; // 兼容汉字
  if (u >= 0xFE30 && u <= 0xFE4F) return true; // 竖排标点
  if (u >= 0xFF00 && u <= 0xFFEF) return true; // 全角
  return false;
}

/// 整份文件严格 UTF-8 校验失败后，判断它是不是「只有零星坏字节的 UTF-8」。
///
/// 在前 64KB 探针上统计合法多字节序列（2/3/4 字节）与坏字节的数量：
///   - 正常 GBK 文本：合法多字节多是碰巧的 2 字节序列（约 0.15 个/字），
///     坏字节约 0.55 个/字节，合法数远小于坏字节的 4 倍；
///   - 坏了一个字节的 UTF-8：合法序列成千上万，坏字节只有个位数。
bool _looksLikeMostlyUtf8(Uint8List bytes) {
  const window = 64 * 1024;
  final end =
      _utf8SafeCut(bytes, bytes.length > window ? window : bytes.length);
  if (end <= 0) return false;
  var valid = 0;
  var invalid = 0;
  var i = 0;
  while (i < end) {
    final b = bytes[i];
    if (b < 0x80) {
      i++;
      continue;
    }
    final need = _utf8SeqLength(bytes, i);
    if (need == 0) {
      invalid++;
      i++;
    } else {
      valid++;
      i += need;
    }
  }
  return valid >= 4 && invalid * 4 <= valid;
}

/// [i] 处若是合法的 UTF-8 多字节序列，返回其字节长度（2/3/4），否则返回 0。
int _utf8SeqLength(Uint8List bytes, int i) {
  final n = bytes.length;
  final b = bytes[i];
  if (b < 0xC2) return 0;
  if (b <= 0xDF) {
    if (i + 1 >= n) return 0;
    final b1 = bytes[i + 1];
    return (b1 >= 0x80 && b1 <= 0xBF) ? 2 : 0;
  }
  if (b <= 0xEF) {
    if (i + 2 >= n) return 0;
    final b1 = bytes[i + 1];
    final b2 = bytes[i + 2];
    if (b2 < 0x80 || b2 > 0xBF) return 0;
    if (b == 0xE0) return (b1 >= 0xA0 && b1 <= 0xBF) ? 3 : 0;
    if (b == 0xED) return (b1 >= 0x80 && b1 <= 0x9F) ? 3 : 0;
    return (b1 >= 0x80 && b1 <= 0xBF) ? 3 : 0;
  }
  if (b <= 0xF4) {
    if (i + 3 >= n) return 0;
    final b1 = bytes[i + 1];
    final b2 = bytes[i + 2];
    final b3 = bytes[i + 3];
    if (b2 < 0x80 || b2 > 0xBF || b3 < 0x80 || b3 > 0xBF) return 0;
    if (b == 0xF0) return (b1 >= 0x90 && b1 <= 0xBF) ? 4 : 0;
    if (b == 0xF4) return (b1 >= 0x80 && b1 <= 0x8F) ? 4 : 0;
    return (b1 >= 0x80 && b1 <= 0xBF) ? 4 : 0;
  }
  return 0;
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

/// 快速 GBK（GBK/GB2312，双字节）解码，可直接用于 RTF `\'hh` 等已知编码的字节流。
///
/// gbk_codec 自带的 `gbk_bytes.decode` 逐字 `ret += char`（字符串反复拼接，
/// O(n²)）：四十多万字节就要近半分钟，几 MB 的整本小说会直接卡死导入。
/// 这里用同一张码表 + StringBuffer 一次过，几十毫秒级。
/// 非法序列：若后继字节根本不是合法的 GBK 尾字节（< 0x40 或 0x7F，通常是
/// 换行/空格/标点），只吞掉首字节出一个 U+FFFD，不连累后面的正常字符；
/// GB18030 的四字节序列（首字节 0x81–0xFE + 0x30–0x39 + …）整体跳过一个
/// U+FFFD，避免把后两字节再拆成乱码。
String decodeGbk(Uint8List bytes) {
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
    final trail = bytes[i];
    if (trail >= 0x30 && trail <= 0x39) {
      // GB18030 四字节序列
      if (i + 2 < bytes.length &&
          bytes[i + 1] >= 0x81 &&
          bytes[i + 1] <= 0xFE &&
          bytes[i + 2] >= 0x30 &&
          bytes[i + 2] <= 0x39) {
        i += 3;
        out.writeCharCode(0xFFFD);
      } else {
        // 不是完整四字节序列：只吞首字节
        out.writeCharCode(0xFFFD);
      }
      continue;
    }
    if (trail < 0x40 || trail == 0x7F) {
      // 后继不是合法尾字节：不消耗它
      out.writeCharCode(0xFFFD);
      continue;
    }
    i++;
    final ch = table[(b << 8) | trail];
    if (ch != null) {
      out.write(ch);
    } else {
      out.writeCharCode(0xFFFD);
    }
  }
  return out.toString();
}

/// 按 Windows 代码页解码字节流（RTF 的 `\'hh`、`\ansicpgN` 用）。
///
/// 支持 936（GBK）、65001（UTF-8）、1251（西里尔）、1252 / 28591 / 20127；
/// 其它代码页按 cp1252 兜底（至少 ASCII 与常见拉丁字符正确）。
String decodeWithCodePage(Uint8List bytes, int codePage) {
  switch (codePage) {
    case 936:
    case 20936:
    case 54936:
      return decodeGbk(bytes);
    case 65001:
      return utf8.decode(bytes, allowMalformed: true);
    case 1251:
      return _decodeSingleByte(bytes, _cp1251High, cp1251: true);
    case 1252:
    case 28591:
    case 20127:
      return _decodeSingleByte(bytes, _cp1252High);
    default:
      return _decodeSingleByte(bytes, _cp1252High);
  }
}

/// 解码带编码声明的标记文本（XHTML / HTML / OPF / FB2 等 XML）。
///
/// 优先看 BOM；其次看 XML 声明 `<?xml … encoding="…"?>` 与
/// `<meta charset>` / `<meta http-equiv="Content-Type" content="…charset=…">`；
/// 都没有声明或声明不认识时走 [decodeText] 自动检测。
/// 以前 EPUB 的 XHTML / OPF 一律 `utf8.decode(allowMalformed: true)`，
/// 声明了 GBK 或 UTF-16 的章节文件会整页变成乱码。
DecodedText decodeMarkupText(Uint8List bytes) {
  // BOM 优先
  if (bytes.length >= 3 &&
      bytes[0] == 0xEF &&
      bytes[1] == 0xBB &&
      bytes[2] == 0xBF) {
    return _decode(bytes);
  }
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xFF && bytes[1] == 0xFE) ||
          (bytes[0] == 0xFE && bytes[1] == 0xFF))) {
    return _decode(bytes);
  }
  final headLen = bytes.length > 4096 ? 4096 : bytes.length;
  final head = latin1.decode(Uint8List.sublistView(bytes, 0, headLen));
  final label = _declaredEncoding(head);
  if (label == null) return _decode(bytes);
  switch (label) {
    case 'gbk':
    case 'gb2312':
    case 'gb18030':
    case 'x-gbk':
    case 'cp936':
    case 'windows-936':
      return DecodedText(
        text: decodeGbk(bytes),
        encoding: TextEncoding.gbk,
        bomLength: 0,
      );
    case 'utf-8':
    case 'utf8':
      return DecodedText(
        text: utf8.decode(bytes, allowMalformed: true),
        encoding: TextEncoding.utf8,
        bomLength: 0,
      );
    case 'utf-16':
    case 'utf-16le':
    case 'utf16le':
    case 'utf-16be':
    case 'utf16be':
    case 'ucs-2':
      return _decode(bytes);
    case 'windows-1251':
    case 'cp1251':
      return DecodedText(
        text: _decodeSingleByte(bytes, _cp1251High, cp1251: true),
        encoding: TextEncoding.cp1251,
        bomLength: 0,
      );
    case 'windows-1252':
    case 'cp1252':
    case 'iso-8859-1':
    case 'latin1':
    case 'latin-1':
      return DecodedText(
        text: _decodeSingleByte(bytes, _cp1252High),
        encoding: TextEncoding.cp1252,
        bomLength: 0,
      );
    default:
      return _decode(bytes);
  }
}

/// 从标记文本头部里找声明的编码名（小写）。找不到返回 null。
String? _declaredEncoding(String head) {
  // XML 声明：<?xml version="1.0" encoding="GBK"?>（必须在头部最前面附近）
  final xml = RegExp(
          r'''^\s*<\?xml[^>]*?encoding\s*=\s*["']\s*([A-Za-z0-9._\-]+)\s*["']''',
          caseSensitive: false)
      .firstMatch(head);
  if (xml != null) return _normalizeLabel(xml.group(1)!);
  // <meta charset="gbk"> / http-equiv Content-Type
  final meta = RegExp(
          r'''<meta[^>]*?charset\s*=\s*["']?\s*([A-Za-z0-9._\-]+)''',
          caseSensitive: false)
      .firstMatch(head);
  if (meta != null) return _normalizeLabel(meta.group(1)!);
  return null;
}

String _normalizeLabel(String raw) {
  final label = raw.trim().toLowerCase().replaceAll('_', '-');
  // GB2312 / GBK 的常见别名统一成 gbk
  if (label.startsWith('gb2312') ||
      label.startsWith('gbk') ||
      label.startsWith('gb18030') ||
      label.startsWith('x-gbk') ||
      label.startsWith('cp936') ||
      label.startsWith('windows-936')) {
    return 'gbk';
  }
  return label;
}

const List<int> _cp1252High = <int>[
  0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021, // 80-87
  0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F, // 88-8F
  0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, // 90-97
  0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178, // 98-9F
];

const List<int> _cp1251High = <int>[
  0x0402, 0x0403, 0x201A, 0x0453, 0x201E, 0x2026, 0x2020, 0x2021, // 80-87
  0x20AC, 0x2030, 0x0409, 0x2039, 0x040A, 0x040C, 0x040B, 0x040F, // 88-8F
  0x0452, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014, // 90-97
  0x0098, 0x2122, 0x0459, 0x203A, 0x045A, 0x045C, 0x045B, 0x045F, // 98-9F
  0x00A0, 0x040E, 0x045E, 0x0408, 0x00A4, 0x0490, 0x00A6, 0x00A7, // A0-A7
  0x0401, 0x00A9, 0x0404, 0x00AB, 0x00AC, 0x00AD, 0x00AE, 0x0407, // A8-AF
  0x00B0, 0x00B1, 0x0406, 0x0456, 0x0491, 0x00B5, 0x00B6, 0x00B7, // B0-B7
  0x0451, 0x2116, 0x0454, 0x00BB, 0x0458, 0x0405, 0x0455, 0x0457, // B8-BF
];

String _decodeSingleByte(Uint8List bytes, List<int> highTable,
    {bool cp1251 = false}) {
  final out = StringBuffer();
  for (final b in bytes) {
    if (b < 0x80) {
      out.writeCharCode(b);
    } else if (b < 0xA0) {
      out.writeCharCode(highTable[b - 0x80]);
    } else if (cp1251) {
      // cp1251: 0xC0–0xFF 是连续的西里尔字母 А..я
      out.writeCharCode(0x0410 + (b - 0xC0));
    } else {
      out.writeCharCode(b);
    }
  }
  return out.toString();
}