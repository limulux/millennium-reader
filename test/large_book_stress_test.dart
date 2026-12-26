// 压力用例：大书导入、复杂 EPUB、超长单章分页。
//
// 只卡很宽的上限（防止数量级回归），真实耗时打印出来供记录。
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/import/epub_importer.dart';
import 'package:paper_book_reader/import/txt_importer.dart';
import 'package:paper_book_reader/layout/layout_cache.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('大块头 TXT：约 400 万字 / 1600 章导入', () {
    final buf = StringBuffer();
    const line = '这是一段用于压力测试的正文内容，包含常见标点、对话“引号”与少量 English words。';
    for (var i = 1; i <= 1600; i++) {
      buf.writeln('第$i章 测试章节$i');
      for (var p = 0; p < 12; p++) {
        buf.writeln(line);
      }
      buf.writeln();
    }
    final bytes = Uint8List.fromList(utf8.encode(buf.toString()));
    final sw = Stopwatch()..start();
    final parsed = parseTxt(bytes, fallbackTitle: '大部头');
    sw.stop();
    // ignore: avoid_print
    print('STRESS txt bytes=${bytes.length} chapters=${parsed.chapters.length} '
        'total=${parsed.totalChars} ms=${sw.elapsedMilliseconds}');
    expect(parsed.chapters.length, greaterThanOrEqualTo(1500));
    expect(parsed.totalChars, greaterThan(600000));
    expect(sw.elapsedMilliseconds, lessThan(15000));
  });

  test('复杂 EPUB：竖排样式 / ruby / 表格 / 嵌套 div 与 12 章', () async {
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
            '</container>');
    final manifest = StringBuffer();
    final spine = StringBuffer();
    for (var i = 1; i <= 12; i++) {
      manifest.write(
          '<item id="c$i" href="Text/ch$i.xhtml" media-type="application/xhtml+xml"/>');
      spine.write('<itemref idref="c$i"/>');
      addText(
          'OEBPS/Text/ch$i.xhtml',
          '<?xml version="1.0" encoding="utf-8"?>'
              '<html xmlns="http://www.w3.org/1999/xhtml"><head><title>第$i章</title>'
              '<style type="text/css">body{writing-mode:vertical-rl;} p{margin:0;text-indent:2em;} '
              '.note{font-size:0.8em;color:#666;}</style></head><body>'
              '<div class="chapter"><h2>第$i章 复杂排版</h2>'
              '<div class="wrap"><p>正文段落，含<ruby>漢字<rt>hàn zì</rt></ruby>与'
              '<span style="font-weight:bold;">加粗</span>以及 English words。</p>'
              '<table border="1"><tr><td>甲</td><td>乙</td></tr>'
              '<tr><td>丙</td><td>丁</td></tr></table>'
              '<p class="note">注：<a href="#n1">链接锚点</a>与 <strong>强调</strong> 都要保住文字。</p>'
              '<ul><li>列表一</li><li>列表二</li></ul>'
              '<blockquote>引用的一句话。</blockquote></div></div>'
              '</body></html>');
    }
    addText(
        'OEBPS/content.opf',
        '<?xml version="1.0" encoding="utf-8"?>'
            '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
            '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
            '<dc:title>复杂排版样书</dc:title><dc:creator>测试作者</dc:creator>'
            '</metadata><manifest>$manifest</manifest>'
            '<spine>$spine</spine></package>');

    final bytes = Uint8List.fromList(ZipEncoder().encode(archive)!);
    final sw = Stopwatch()..start();
    final parsed = await parseEpub(bytes,
        fallbackTitle: '复杂排版样书',
        imageDir: 'stress',
        inMemory: true);
    sw.stop();
    // ignore: avoid_print
    print('STRESS epub bytes=${bytes.length} chapters=${parsed.book.chapters.length} '
        'ms=${sw.elapsedMilliseconds}');
    expect(parsed.book.chapters.length, 12);
    final allText = parsed.book.chapters.map((c) => c.content).join('\n');
    expect(allText, contains('正文段落'));
    expect(allText, contains('漢字'));
    expect(allText, contains('列表一'));
    expect(allText, contains('引用的一句话'));
    expect(allText, isNot(contains('<td>')));
    expect(sw.elapsedMilliseconds, lessThan(10000));
  });

  test('超长单章（约 12 万字）同步分页', () {
    final buf = StringBuffer();
    const para = '长段落用于分页压力测试，段落里混有标点与短句。对话会短一些。';
    for (var i = 0; i < 2600; i++) {
      buf.writeln('$para 第${i % 100}次循环。');
    }
    final content = buf.toString();
    final service = LayoutService();
    final sw = Stopwatch()..start();
    final pages = service.paginate(
      bookId: 1,
      chapterIndex: 0,
      chapterTitle: '超长章节',
      content: content,
      pageSize: const Size(390, 844),
      theme: BookTheme.standard,
      applyChapterTitleSpacing: true,
    );
    sw.stop();
    // ignore: avoid_print
    print('STRESS paginate chars=${content.length} pages=${pages.length} '
        'ms=${sw.elapsedMilliseconds}');
    expect(pages.length, greaterThan(100));
    expect(pages.first.isFirstPage, isTrue);
    expect(pages.last.isLastPage, isTrue);
    expect(pages.last.endOffset, greaterThan(content.length - 2));
    expect(sw.elapsedMilliseconds, lessThan(15000));
  });
}
