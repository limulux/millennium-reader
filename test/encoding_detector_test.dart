import 'dart:convert';
import 'dart:typed_data';

import 'package:gbk_codec/gbk_codec.dart' show gbk_bytes;
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/import/encoding_detector.dart';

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
}
