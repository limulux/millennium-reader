// EPUB 导入回归测试。
//
// 用内存里现造的一本迷你 EPUB 覆盖几个真实书里踩过的坑：
//   1) XHTML 里的相对路径 `../Images/x.png` 必须相对 **XHTML 所在目录** 解析
//      （以前相对 OPF 目录解析，把 OEBPS 弹掉了 → 内嵌图全部丢失）；
//   2) 图片文件名插值 `$_extOf(path)` 会被当成变量插值（闭包 toString）→ 文件名非法，
//      必须写 `${_extOf(path)}`；
//   3) `<head><title>` 里的文字不能漏进正文；
//   4) 标题要能从 `<h4>` + 紧跟的短段落（`<p>序章</p>`）里认出来，并从正文里去掉。

import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paper_book_reader/import/epub_importer.dart';

/// 1×1 的合法 PNG（RGB 200,180,160）。
final Uint8List _png = Uint8List.fromList(<int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x02,
  0x00,
  0x00,
  0x00,
  0x90,
  0x77,
  0x53,
  0xDE,
  0x00,
  0x00,
  0x00,
  0x0C,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x38,
  0xB1,
  0x65,
  0x01,
  0x00,
  0x04,
  0x64,
  0x02,
  0x1D,
  0x8D,
  0xCC,
  0x33,
  0x01,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
]);

Uint8List _buildEpub() {
  final archive = Archive();
  void addText(String name, String text) {
    final bytes = utf8.encode(text);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  addText('mimetype', 'application/epub+zip');
  addText(
    'META-INF/container.xml',
    '<?xml version="1.0"?>'
        '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles>'
        '</container>',
  );
  addText(
    'OEBPS/content.opf',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:title>测试书</dc:title><dc:creator>测试作者</dc:creator>'
        '</metadata><manifest>'
        '<item id="c1" href="Text/ch1.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="c2" href="Text/ch2.xhtml" media-type="application/xhtml+xml"/>'
        '<item id="img" href="Images/pic.png" media-type="image/png"/>'
        '</manifest><spine><itemref idref="c1"/><itemref idref="c2"/></spine>'
        '</package>',
  );
  // 第 1 章：h4 + 短段落作标题，正文里带一张 `../Images/` 相对路径的图
  addText(
    'OEBPS/Text/ch1.xhtml',
    '<?xml version="1.0" encoding="utf-8"?>'
        '<html><head><title>不要漏进正文</title></head><body><div>'
        '<h4>第一部 士兵的女儿</h4>'
        '<p class="pius1">序章</p>'
        '<p>本须丽乃爱书。</p>'
        '<p>第二段。</p>'
        '<img src="../Images/pic.png" />'
        '</div></body></html>',
  );
  // 第 2 章：只有短首段，没有 h 标签
  addText(
    'OEBPS/Text/ch2.xhtml',
    '<html><head><title></title></head><body>'
        '<p>新生活</p><p>第一段。</p><p>第二段。</p></body></html>',
  );
  archive.addFile(ArchiveFile('OEBPS/Images/pic.png', _png.length, _png));
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('后台解析 EPUB 保留图片尺寸与内容', () async {
    final parsed = await compute(_parseInWorker, _buildEpub());
    expect(parsed.book.title, '测试书');
    expect(parsed.chapterImages[0]!.first.width, 1);
    expect(parsed.chapterImages[0]!.first.bytes, orderedEquals(_png));
  });

  test('内存导入保留章节插图及原始字节', () async {
    final parsed = await parseEpub(
      _buildEpub(),
      fallbackTitle: '未知',
      imageDir: 'memory_book',
      inMemory: true,
    );
    expect(parsed.chapterImages[0], hasLength(1));
    expect(parsed.chapterImages[0]!.first.bytes, orderedEquals(_png));
    expect(parsed.chapterImages[0]!.first.width, 1);
    expect(parsed.chapterImages[1], isEmpty);
  });

  test('EPUB 导入：路径归一化 / 标题 / 去 head / 内嵌图', () async {
    final tmp = Directory.systemTemp.createTempSync('epub_test_');
    addTearDown(() => tmp.deleteSync(recursive: true));

    final parsed = await parseEpub(
      _buildEpub(),
      fallbackTitle: '未知',
      imageDir: '${tmp.path}/images',
    );

    expect(parsed.book.title, '测试书');
    expect(parsed.book.author, '测试作者');
    expect(parsed.book.chapters.length, 2);

    final c1 = parsed.book.chapters[0];
    // 标题取 h4 后面那个短段落（对读者更有信息量），且正文里不再重复出现
    expect(c1.title, '序章');
    expect(c1.content.split('\n').first, '第一部 士兵的女儿');
    expect(c1.content, isNot(contains('序章')));
    // <head><title> 不能漏进正文
    expect(c1.content, isNot(contains('不要漏进正文')));
    expect(c1.content, contains('本须丽乃爱书。'));

    final c2 = parsed.book.chapters[1];
    expect(c2.title, '新生活');
    expect(c2.content, isNot(contains('新生活')));
    expect(c2.content.split('\n'), <String>['第一段。', '第二段。']);

    // 内嵌图：路径 `../Images/pic.png` 要解析到 OEBPS/Images/pic.png 并落盘
    expect(parsed.images.length, 1);
    expect(File(parsed.images.first.path).existsSync(), isTrue);
    expect(File(parsed.images.first.path).path, endsWith('.png'));
    expect(parsed.images.first.width, 1);
    expect(parsed.images.first.height, 1);
  });
}

Future<ParsedEpub> _parseInWorker(Uint8List bytes) =>
    parseEpub(bytes, fallbackTitle: '测试', imageDir: 'worker', inMemory: true);
