import 'dart:convert';
import 'dart:typed_data';

import 'package:gbk_codec/gbk_codec.dart' show gbk_bytes;
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/import/encoding_detector.dart';
import 'package:paper_book_reader/import/html_entities.dart';

/// 把字符串按「UTF-16（无 BOM）」编码成字节。
Uint8List _utf16Bytes(String text, {required bool le}) {
  final units = text.codeUnits;
  final out = Uint8List(units.length * 2);
  for (var i = 0; i < units.length; i++) {
    if (le) {
      out[i * 2] = units[i] & 0xFF;
      out[i * 2 + 1] = units[i] >> 8;
    } else {
      out[i * 2] = units[i] >> 8;
      out[i * 2 + 1] = units[i] & 0xFF;
    }
  }
  return out;
}

void main() {
  test('大 UTF-8 文本在 4096 字节切到汉字中间时仍判为 UTF-8', () {
    // 让第 4096 字节正好落在一个三字节汉字中间
    final filler = 'a' * 4094;
    final text = '$filler中文测试正文，滚动多字节日志。' * 20;
    final bytes = Uint8List.fromList(utf8.encode(text));
    expect(detectEncoding(bytes), TextEncoding.utf8);
    final decoded = decodeText(bytes);
    expect(decoded.encoding, TextEncoding.utf8);
    expect(decoded.text, text);
  });

  test('GBK 文件正确识别并快速解码', () {
    final text = List.generate(800, (i) => '第${i + 1}章 测试章节\n这是一段中文GBK正文，包含标点与对话。').join('\n');
    final bytes = Uint8List.fromList(gbk_bytes.encode(text));
    final sw = Stopwatch()..start();
    final decoded = decodeText(bytes);
    sw.stop();
    expect(decoded.encoding, TextEncoding.gbk);
    expect(decoded.text, text);
    // 以前逐字拼字符串，几十万字节要几十秒；现在应在一秒内
    expect(sw.elapsedMilliseconds, lessThan(1000));
  });

  test('前 4KB 是纯 ASCII、后面是 GBK 的文件仍判为 GBK（以前误判 UTF-8 解出乱码）', () {
    final prefix = 'Preface in plain ASCII.\n' * 300; // 7500 字节 ASCII
    final body = '第一章 测试\n这是中文GBK正文，不能被当成UTF-8解坏。' * 30;
    final text = '$prefix$body';
    final bytes = Uint8List.fromList(gbk_bytes.encode(text));
    expect(bytes.length, greaterThan(4096));
    expect(detectEncoding(bytes), TextEncoding.gbk);
    final decoded = decodeText(bytes);
    expect(decoded.encoding, TextEncoding.gbk);
    expect(decoded.text, text);
    expect(decoded.text, isNot(contains('\uFFFD')));
  });

  test('UTF-8 文本里只有一个坏字节时仍按 UTF-8 解码（以前整本被当 GBK 成乱码）', () {
    final text = List.generate(200, (i) => '第${i + 1}章 这是正常的中文UTF-8正文，带标点。').join('\n');
    final bytes = Uint8List.fromList(utf8.encode(text));
    bytes[bytes.length ~/ 2] = 0xFF; // 模拟损坏/截断的一个字节
    final decoded = decodeText(bytes);
    expect(decoded.encoding, TextEncoding.utf8);
    // 只有坏字节附近出 U+FFFD，其余正文完好
    final replaced = '\uFFFD'.allMatches(decoded.text).length;
    expect(replaced, lessThanOrEqualTo(3));
    expect(decoded.text, contains('第200章 这是正常的中文UTF-8正文，带标点。'));
  });

  test('正常的 GBK 文本即使含有碰巧合法的 UTF-8 字节序列也不会被抢救成 UTF-8', () {
    final text = List.generate(300, (i) => '第${i + 1}章 这是一段中文GBK正文，含English与数字123。').join('\n');
    final bytes = Uint8List.fromList(gbk_bytes.encode(text));
    final decoded = decodeText(bytes);
    expect(decoded.encoding, TextEncoding.gbk);
    expect(decoded.text, text);
  });

  test('无 BOM、以中文为主的 UTF-16LE（只有换行和数字是 ASCII）也能识别', () {
    final text = List.generate(150, (i) => '第${i + 1}章，全角标点。').join('\n');
    final bytes = _utf16Bytes(text, le: true);
    expect(detectEncoding(bytes), TextEncoding.utf16le);
    expect(decodeText(bytes).text, text);
  });

  test('无 BOM 的 UTF-16BE 中文也能识别', () {
    final text = List.generate(100, (i) => '第${i + 1}章 大端序UTF-16中文正文。').join('\n');
    final bytes = _utf16Bytes(text, le: false);
    expect(detectEncoding(bytes), TextEncoding.utf16be);
    expect(decodeText(bytes).text, text);
  });

  test('带 BOM 的 UTF-16LE / UTF-8 照旧', () {
    const text = '第一章 带BOM的UTF-16文本。';
    final le = Uint8List.fromList([0xFF, 0xFE, ..._utf16Bytes(text, le: true)]);
    expect(decodeText(le).encoding, TextEncoding.utf16le);
    expect(decodeText(le).text, text);
    final u8 = Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(text)]);
    expect(decodeText(u8).encoding, TextEncoding.utf8);
    expect(decodeText(u8).text, text);
    expect(decodeText(u8).bomLength, 3);
  });

  test('GB18030 四字节序列只出一个 U+FFFD，前后文字不连坐', () {
    final bytes = Uint8List.fromList(<int>[
      ...gbk_bytes.encode('前'),
      0x90, 0x30, 0x81, 0x30, // GB18030 四字节（U+10000）
      ...gbk_bytes.encode('后'),
    ]);
    final decoded = decodeText(bytes);
    expect(decoded.encoding, TextEncoding.gbk);
    expect(decoded.text, '前\uFFFD后');
  });

  test('GBK 首字节后面跟的是换行等非尾字节时，不吞掉后面的正常字符', () {
    final bytes = Uint8List.fromList(<int>[
      ...gbk_bytes.encode('前'),
      0xB0, // 孤立的 GBK 首字节
      0x0A, // 换行（< 0x40，不是合法尾字节）
      ...gbk_bytes.encode('后'),
    ]);
    final decoded = decodeText(bytes);
    expect(decoded.text, '前\uFFFD\n后');
  });

  test('decodeMarkupText：XML 声明 / meta charset 声明的 GBK、UTF-8、windows-1251', () {
    final gbkXml = Uint8List.fromList(gbk_bytes.encode(
        '<?xml version="1.0" encoding="gbk"?><html><body><p>中文GBK章节</p></body></html>'));
    final d1 = decodeMarkupText(gbkXml);
    expect(d1.encoding, TextEncoding.gbk);
    expect(d1.text, contains('<p>中文GBK章节</p>'));

    final gbkMeta = Uint8List.fromList(gbk_bytes.encode(
        '<html><head><meta charset="gb2312"></head><body>没有XML声明但声明的GBK</body></html>'));
    final d2 = decodeMarkupText(gbkMeta);
    expect(d2.encoding, TextEncoding.gbk);
    expect(d2.text, contains('没有XML声明但声明的GBK'));

    final u8 = Uint8List.fromList(utf8.encode(
        '<?xml version="1.0" encoding="utf-8"?><html><body>正常UTF-8</body></html>'));
    expect(decodeMarkupText(u8).encoding, TextEncoding.utf8);
    expect(decodeMarkupText(u8).text, contains('正常UTF-8'));

    // windows-1251：Война = C2 EE E9 ED E0
    final cp1251 = Uint8List.fromList(<int>[
      ...ascii.encode('<?xml version="1.0" encoding="windows-1251"?><t>'),
      0xC2, 0xEE, 0xE9, 0xED, 0xE0,
      ...ascii.encode('</t>'),
    ]);
    final d3 = decodeMarkupText(cp1251);
    expect(d3.encoding, TextEncoding.cp1251);
    expect(d3.text, contains('<t>Война</t>'));
  });

  test('decodeHtmlEntities：命名实体与数字实体', () {
    expect(decodeHtmlEntities('a&mdash;b&hellip;&ldquo;引号&rdquo;&nbsp;&amp;&lt;&gt;'),
        'a—b…“引号” &<>');
    expect(decodeHtmlEntities('&#20013;&#x6587;&#X1F600;'), '中文😀');
    // 认不出的保持原样
    expect(decodeHtmlEntities('&unknownentity; &amp'), '&unknownentity; &amp');
  });
}