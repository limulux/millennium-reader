// 新导入格式回归测试：HTML / Markdown / DOCX / FB2 / RTF 以及统一的格式分派入口，
// 外加 EPUB 里「声明了 GBK 的 XHTML 章节」解码回归。
import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:gbk_codec/gbk_codec.dart' show gbk_bytes;

import 'package:paper_book_reader/import/book_importer.dart';
import 'package:paper_book_reader/import/docx_importer.dart';
import 'package:paper_book_reader/import/epub_importer.dart';
import 'package:paper_book_reader/import/fb2_importer.dart';
import 'package:paper_book_reader/import/html_importer.dart';
import 'package:paper_book_reader/import/markdown_importer.dart';
import 'package:paper_book_reader/import/rtf_importer.dart';

Uint8List _u8(String s) => Uint8List.fromList(utf8.encode(s));

Uint8List _zip(Map<String, List<int>> entries) {
  final archive = Archive();
  entries.forEach((name, bytes) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  });
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

// ───────────────────────────── HTML ─────────────────────────────

const String _htmlPage = '''<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>网页之书</title>
<meta property="og:novel:author" content="作者乙">
<style>p{color:red}</style><script>var x="<h1>不该出现的脚本</h1>";</script></head>
<body>
<nav><a href="#">首页</a></nav>
<h1>第一卷 启程</h1>
<p>第一段&mdash;带&ldquo;引号&rdquo;与&hellip;</p>
<p>有<ruby>漢字<rt>hànzì</rt></ruby>的段落。<br>换行后的句子。</p>
<h2>第一章 出发</h2>
<p>章节正文一。</p>
<h2>第二章 到达</h2>
<p>章节正文二。</p>
</body></html>''';

// ───────────────────────────── Markdown ─────────────────────────────

const String _mdDoc = '''---
title: 笔记之书
author: 某某
---
# 笔记之书

前言段落，含 **加粗** 与 [链接](https://example.com) 和 ![图](a.png)。

## 第一章 起步

- 列表项一
- 列表项二 含 `code` 与 ~~删除~~

```dart
# 这不是标题
final x = 1;
```

## 第二章 前进

> 引用的话
> 第二行

| 列A | 列B |
| --- | --- |
| 甲 | 乙 |
''';

// ───────────────────────────── DOCX ─────────────────────────────

const String _docxNs =
    'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"';

Uint8List _buildDocx({
  required String documentXml,
  String? stylesXml,
  String? coreXml,
}) {
  final entries = <String, List<int>>{
    'word/document.xml': utf8.encode(documentXml),
  };
  if (stylesXml != null) entries['word/styles.xml'] = utf8.encode(stylesXml);
  if (coreXml != null) entries['docProps/core.xml'] = utf8.encode(coreXml);
  return _zip(entries);
}

// ───────────────────────────── FB2 ─────────────────────────────

const String _fb2Xml = '''<?xml version="1.0" encoding="utf-8"?>
<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0" xmlns:l="http://www.w3.org/1999/xlink">
<description><title-info><book-title>FB2 之书</book-title>
<author><first-name>列夫</first-name><last-name>托尔斯泰</last-name></author></title-info></description>
<body><title><p>FB2 之书</p></title>
<section><title><p>第一章 开场</p></title><p>第一段。</p><empty-line/><p>第二段。</p></section>
<section><title><p>第二章 落幕</p></title><p>第三段。</p><subtitle>小标题</subtitle><p>第四段。</p></section>
</body>
<body name="notes"><title><p>注释</p></title><section><title><p>1</p></title><p>注文。</p></section></body>
</FictionBook>''';

List<int> _cp1251(String s) {
  final out = <int>[];
  for (final c in s.codeUnits) {
    if (c < 0x80) {
      out.add(c);
    } else if (c >= 0x0410 && c <= 0x044F) {
      out.add(0xC0 + (c - 0x0410));
    } else if (c == 0x0401) {
      out.add(0xA8);
    } else if (c == 0x0451) {
      out.add(0xB8);
    } else {
      out.add(0x3F);
    }
  }
  return out;
}

// ───────────────────────────── RTF ─────────────────────────────

/// 把字符串编码成 RTF 的 `\'hh` 字节转义（按 GBK 代码页）。
String _rtfGbk(String s) {
  final sb = StringBuffer();
  for (final b in gbk_bytes.encode(s)) {
    if (b < 0x80 && b != 0x5C && b != 0x7B && b != 0x7D) {
      sb.writeCharCode(b);
    } else {
      sb.write("\\'${b.toRadixString(16).padLeft(2, '0')}");
    }
  }
  return sb.toString();
}

String _buildRtfGbk() {
  final sb = StringBuffer();
  sb.write('{\\rtf1\\ansi\\ansicpg936\\deff0');
  sb.write('{\\fonttbl{\\f0\\fnil\\fcharset134 ${_rtfGbk('宋体')};}}');
  sb.write('{\\stylesheet{\\s0 Normal;}}');
  sb.write('{\\info{\\title ${_rtfGbk('测试书')}}{\\author ${_rtfGbk('作者甲')}}}');
  sb.write('\\viewkind4\\uc1\\pard\\f0\\fs21 ');
  sb.write('${_rtfGbk('第1章 开始')}\\par ');
  sb.write('${_rtfGbk('正文第一段，带标点。')}\\par ');
  sb.write('{\\*\\generator Msftedit;}{\\pict\\pngblip 89504e47}');
  sb.write('${_rtfGbk('第2章 继续')}\\par ');
  sb.write('${_rtfGbk('正文第二段。')}}');
  return sb.toString();
}

// ───────────────────────────── EPUB（GBK XHTML）─────────────────────────────

Uint8List _buildGbkEpub() {
  final archive = Archive();
  void addBytes(String name, List<int> bytes) {
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  addBytes('mimetype', utf8.encode('application/epub+zip'));
  addBytes(
    'META-INF/container.xml',
    utf8.encode('<?xml version="1.0"?>'
        '<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
        '<rootfiles><rootfile full-path="OEBPS/content.opf"/></rootfiles>'
        '</container>'),
  );
  addBytes(
    'OEBPS/content.opf',
    utf8.encode('<?xml version="1.0" encoding="utf-8"?>'
        '<package xmlns="http://www.idpf.org/2007/opf" version="2.0">'
        '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
        '<dc:title>GBK书</dc:title><dc:creator>作者丙</dc:creator></metadata>'
        '<manifest><item id="c1" href="Text/ch1.xhtml" '
        'media-type="application/xhtml+xml"/></manifest>'
        '<spine><itemref idref="c1"/></spine></package>'),
  );
  addBytes(
    'OEBPS/Text/ch1.xhtml',
    gbk_bytes.encode('<html xmlns="http://www.w3.org/1999/xhtml"><head>'
        '<meta http-equiv="Content-Type" content="text/html; charset=gbk"/>'
        '<title>第一章</title></head><body>'
        '<h1>第一章 乱码测试</h1>'
        '<p>这是中文正文&mdash;实体，后面还有足够多的字，所以它不像标题。</p>'
        '<p>第二段。</p>'
        '</body></html>'),
  );
  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  group('HTML', () {
    test('标题 / 作者 meta、h1–h3 切章、实体与注音处理、脚本样式导航丢弃', () {
      final parsed = parseHtmlText(_htmlPage, fallbackTitle: '网页之书');
      expect(parsed.title, '网页之书');
      expect(parsed.author, '作者乙');
      expect(parsed.chapters.map((c) => c.title).toList(),
          <String>['第一卷 启程', '第一章 出发', '第二章 到达']);
      expect(parsed.chapters[0].content,
          '第一段—带“引号”与…\n有漢字的段落。\n换行后的句子。');
      expect(parsed.chapters[1].content, '章节正文一。');
      expect(parsed.chapters[2].content, '章节正文二。');
      final all = parsed.chapters.map((c) => c.content).join('\n');
      expect(all, isNot(contains('不该出现的脚本')));
      expect(all, isNot(contains('首页')));
      expect(all, isNot(contains('color:red')));
      expect(all, isNot(contains('hànzì')));
    });

    test('GBK 编码（<meta charset=gb2312>）的网页正确解码并切章', () {
      const html = '<html><head><meta charset="gb2312"><title>古早网页</title></head>'
          '<body><h1>第一章 起始</h1><p>这是GBK编码的中文正文。</p>'
          '<h2>第二章 继续</h2><p>第二段中文。</p></body></html>';
      final parsed = parseHtml(Uint8List.fromList(gbk_bytes.encode(html)),
          fallbackTitle: '古早网页');
      expect(parsed.title, '古早网页');
      expect(parsed.chapters.length, 2);
      expect(parsed.chapters[0].title, '第一章 起始');
      expect(parsed.chapters[0].content, '这是GBK编码的中文正文。');
      expect(parsed.chapters[1].content, '第二段中文。');
    });

    test('没有标题标签的网页：按正文「第X章」切分', () {
      const html = '<html><body><p>第1章 甲</p><p>内容甲。</p>'
          '<p>第2章 乙</p><p>内容乙。</p></body></html>';
      final parsed = parseHtmlText(html, fallbackTitle: '备用书名');
      expect(parsed.title, '备用书名');
      expect(parsed.chapters.map((c) => c.title).toList(), <String>['第1章 甲', '第2章 乙']);
      expect(parsed.chapters[0].content, '内容甲。');
      expect(parsed.chapters[1].content, '内容乙。');
    });

    test('og:novel:book_name 优先于 <title>', () {
      const html = '<html><head><title>第1章 标题_某某小说网</title>'
          '<meta property="og:novel:book_name" content="真正的书名"/>'
          '<meta name="author" content="作者丁"/></head>'
          '<body><p>正文。</p></body></html>';
      final parsed = parseHtmlText(html, fallbackTitle: '文件名');
      expect(parsed.title, '真正的书名');
      expect(parsed.author, '作者丁');
    });
  });

  group('Markdown', () {
    test('front matter / 单 h1 作书名、h2 切章、标记清理、代码块 # 不当标题', () {
      final parsed = parseMarkdownText(_mdDoc, fallbackTitle: 'md 文件');
      expect(parsed.title, '笔记之书');
      expect(parsed.author, '某某');
      expect(parsed.chapters.map((c) => c.title).toList(),
          <String>['前言', '第一章 起步', '第二章 前进']);

      final preface = parsed.chapters[0].content;
      expect(preface, '前言段落，含 加粗 与 链接 和 图。');
      expect(preface, isNot(contains('**')));
      expect(preface, isNot(contains('http')));

      final c1 = parsed.chapters[1].content;
      expect(c1, contains('列表项一'));
      expect(c1, contains('列表项二 含 code 与 删除'));
      expect(c1, contains('# 这不是标题')); // 代码块内容原样保留，但不是章节标题
      expect(c1, contains('final x = 1;'));

      final c2 = parsed.chapters[2].content;
      expect(c2.split('\n'), containsAll(<String>['引用的话', '第二行', '列A 列B', '甲 乙']));
      expect(c2, isNot(contains('---')));
      // 代码块里的 # 没有被当成章节
      expect(parsed.chapters.any((c) => c.title.contains('这不是标题')), isFalse);
    });

    test('没有 Markdown 标题时按「第X章」切分', () {
      const md = '第1章 起\n\n正文一。\n\n第2章 承\n\n正文二。';
      final parsed = parseMarkdownText(md, fallbackTitle: 'md 文件');
      expect(parsed.title, 'md 文件');
      expect(parsed.chapters.map((c) => c.title).toList(), <String>['第1章 起', '第2章 承']);
      expect(parsed.chapters[0].content, '正文一。');
      expect(parsed.chapters[1].content, '正文二。');
    });

    test('Setext 标题与多个一级标题：全部当章节', () {
      const md = '第一章\n=====\n\n正文甲。\n\n第二章\n=====\n\n正文乙。';
      final parsed = parseMarkdownText(md, fallbackTitle: 'md 文件');
      expect(parsed.chapters.map((c) => c.title).toList(), <String>['第一章', '第二章']);
      expect(parsed.chapters[0].content, '正文甲。');
    });
  });

  group('DOCX', () {
    const styles = '''<?xml version="1.0" encoding="UTF-8"?>
<w:styles xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main">
<w:style w:type="paragraph" w:styleId="1"><w:name w:val="heading 1"/></w:style>
<w:style w:type="paragraph" w:styleId="2"><w:name w:val="heading 2"/></w:style>
</w:styles>''';
    const core = '''<?xml version="1.0" encoding="UTF-8"?>
<cp:coreProperties xmlns:cp="http://schemas.openxmlformats.org/package/2006/metadata/core-properties"
 xmlns:dc="http://purl.org/dc/elements/1.1/">
<dc:title>文档书名</dc:title><dc:creator>文档作者</dc:creator></cp:coreProperties>''';
    const documentXml = '''<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<w:document $_docxNs><w:body>
<w:p><w:pPr><w:pStyle w:val="1"/></w:pPr><w:r><w:t>第一章 初入</w:t></w:r></w:p>
<w:p><w:r><w:t>这是第一段。</w:t></w:r><w:r><w:tab/><w:t>带制表符</w:t></w:r></w:p>
<w:p><w:pPr><w:pStyle w:val="2"/></w:pPr><w:r><w:t>第二章 再会</w:t></w:r></w:p>
<w:p><w:r><w:t>第二段</w:t></w:r><w:r><w:br/><w:t>软换行</w:t></w:r></w:p>
<w:p><w:del w:id="1"><w:r><w:delText>删掉的</w:delText></w:r></w:del><w:r><w:t>保留的</w:t></w:r></w:p>
</w:body></w:document>''';

    test('中文 Word styleId="1"/"2" 对照 styles.xml 识别标题、core.xml 取书名作者', () {
      final parsed = parseDocx(
        _buildDocx(documentXml: documentXml, stylesXml: styles, coreXml: core),
        fallbackTitle: 'docx 文件',
      );
      expect(parsed.title, '文档书名');
      expect(parsed.author, '文档作者');
      expect(parsed.chapters.map((c) => c.title).toList(), <String>['第一章 初入', '第二章 再会']);
      expect(parsed.chapters[0].content, '这是第一段。 带制表符');
      expect(parsed.chapters[1].content, '第二段\n软换行\n保留的');
      expect(parsed.chapters[1].content, isNot(contains('删掉的')));
    });

    test('没有 styles.xml 时直接按 Heading1 / Heading2 样式名识别', () {
      const doc = '''<?xml version="1.0" encoding="UTF-8"?>
<w:document $_docxNs><w:body>
<w:p><w:pPr><w:pStyle w:val="Heading1"/></w:pPr><w:r><w:t>Chapter One</w:t></w:r></w:p>
<w:p><w:r><w:t>First paragraph.</w:t></w:r></w:p>
<w:p><w:pPr><w:pStyle w:val="Heading2"/></w:pPr><w:r><w:t>Chapter Two</w:t></w:r></w:p>
<w:p><w:r><w:t>Second paragraph.</w:t></w:r></w:p>
</w:body></w:document>''';
      final parsed = parseDocx(_buildDocx(documentXml: doc), fallbackTitle: 'docx 文件');
      expect(parsed.title, 'docx 文件');
      expect(parsed.chapters.map((c) => c.title).toList(), <String>['Chapter One', 'Chapter Two']);
      expect(parsed.chapters[0].content, 'First paragraph.');
    });

    test('没有标题样式的 DOCX：按正文「第X章」切分', () {
      const doc = '''<?xml version="1.0" encoding="UTF-8"?>
<w:document $_docxNs><w:body>
<w:p><w:r><w:t>第1章 起</w:t></w:r></w:p>
<w:p><w:r><w:t>正文一。</w:t></w:r></w:p>
<w:p><w:r><w:t>第2章 承</w:t></w:r></w:p>
<w:p><w:r><w:t>正文二。</w:t></w:r></w:p>
</w:body></w:document>''';
      final parsed = parseDocx(_buildDocx(documentXml: doc), fallbackTitle: 'docx 文件');
      expect(parsed.chapters.map((c) => c.title).toList(), <String>['第1章 起', '第2章 承']);
      expect(parsed.chapters[0].content, '正文一。');
      expect(parsed.chapters[1].content, '正文二。');
    });

    test('不是 ZIP / 缺少 document.xml 的文件给出明确的 FormatException', () {
      expect(
        () => parseDocx(_u8('这不是一个 docx 文件'), fallbackTitle: 'x'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('DOCX'))),
      );
      expect(
        () => parseDocx(_zip(<String, List<int>>{'a.txt': utf8.encode('hi')}), fallbackTitle: 'x'),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('document.xml'))),
      );
    });
  });

  group('FB2', () {
    test('title-info 书名作者、section title 切章、subtitle、注释 body', () {
      final parsed = parseFb2(_u8(_fb2Xml), fallbackTitle: 'fb2 文件');
      expect(parsed.title, 'FB2 之书');
      expect(parsed.author, '列夫 托尔斯泰');
      expect(parsed.chapters.map((c) => c.title).toList(),
          <String>['第一章 开场', '第二章 落幕', '注释', '1']);
      expect(parsed.chapters[0].content, '第一段。\n第二段。');
      expect(parsed.chapters[1].content, '第三段。\n小标题\n第四段。');
      expect(parsed.chapters[3].content, '注文。');
    });

    test('windows-1251 声明的俄文 FB2 正确解码', () {
      const head = '<?xml version="1.0" encoding="windows-1251"?>'
          '<FictionBook xmlns="http://www.gribuser.ru/xml/fictionbook/2.0">'
          '<description><title-info><book-title>';
      const mid = '</book-title><author><first-name>Лев</first-name>'
          '<last-name>Толстой</last-name></author></title-info></description>'
          '<body><section><title><p>';
      const tail = '</p></title><p>';
      const end = '</p></section></body></FictionBook>';
      final bytes = Uint8List.fromList(<int>[
        ..._cp1251(head),
        ..._cp1251('Война и мир'),
        ..._cp1251(mid),
        ..._cp1251('Глава первая'),
        ..._cp1251(tail),
        ..._cp1251('Текст первой главы.'),
        ..._cp1251(end),
      ]);
      final parsed = parseFb2(bytes, fallbackTitle: 'fb2 文件');
      expect(parsed.title, 'Война и мир');
      expect(parsed.author, 'Лев Толстой');
      expect(parsed.chapters[0].title, 'Глава первая');
      expect(parsed.chapters[0].content, 'Текст первой главы.');
    });

    test('根元素不是 FictionBook 时抛出 FormatException', () {
      expect(
        () => parseFb2(_u8('<html><body>no</body></html>'), fallbackTitle: 'x'),
        throwsA(isA<FormatException>()),
      );
    });
  });

  group('RTF', () {
    test('ansicpg936 的 \'hh 字节转义、info 标题作者、字体表/图片/可忽略目标跳过', () {
      final rtf = _buildRtfGbk();
      final parsed = parseRtf(Uint8List.fromList(latin1.encode(rtf)), fallbackTitle: 'rtf 文件');
      expect(parsed.title, '测试书');
      expect(parsed.author, '作者甲');
      expect(parsed.chapters.map((c) => c.title).toList(), <String>['第1章 开始', '第2章 继续']);
      expect(parsed.chapters[0].content, '正文第一段，带标点。');
      expect(parsed.chapters[1].content, '正文第二段。');
      expect(parsed.totalChars, '正文第一段，带标点。正文第二段。'.length);
    });

    test(r'\uN Unicode 转义 + \uc1 回退字符跳过 + 符号控制字', () {
      const rtf = '{\\rtf1\\ansi\\ansicpg1252\\uc1\\pard '
          '\\u31532?\\u19968?\\u31456? \\lquote\\u20320?\\rquote\\par '
          '\\u27491?\\u25991?\\line \\emdash\\~\\endash}';
      final parsed = parseRtf(Uint8List.fromList(latin1.encode(rtf)), fallbackTitle: 'rtf 文件');
      expect(parsed.chapters.first.title, '第一章 ‘你’');
      expect(parsed.chapters.first.content, '正文\n— –');
    });

    test('空文件 / 非 RTF 文本不会崩，按纯文本兜底', () {
      final parsed = parseRtf(_u8(''), fallbackTitle: 'rtf 文件');
      expect(parsed.chapters, isNotEmpty);
      expect(parsed.title, 'rtf 文件');
    });
  });

  group('EPUB 编码回归', () {
    test('声明了 GBK 的 XHTML 章节不再按 UTF-8 解成乱码，命名实体也能解', () async {
      final parsed = await parseEpub(_buildGbkEpub(),
          fallbackTitle: 'fallback', imageDir: 'memory_gbk_epub', inMemory: true);
      expect(parsed.book.title, 'GBK书');
      expect(parsed.book.author, '作者丙');
      expect(parsed.book.chapters.length, 1);
      expect(parsed.book.chapters[0].title, '第一章 乱码测试');
      expect(parsed.book.chapters[0].content,
          '这是中文正文—实体，后面还有足够多的字，所以它不像标题。\n第二段。');
    });
  });

  group('统一分派入口', () {
    test('isSupportedBookFile 按扩展名判断，不区分大小写', () {
      for (final name in [
        'a.epub', 'a.TXT', 'a.html', 'a.HTM', 'a.xhtml', 'a.md', 'a.MARKDOWN',
        'a.docx', 'a.fb2', 'a.rtf',
      ]) {
        expect(isSupportedBookFile(name), isTrue, reason: name);
      }
      for (final name in ['a.pdf', 'a.mobi', 'a.azw3', 'a.zip', 'noext', 'a.']) {
        expect(isSupportedBookFile(name), isFalse, reason: name);
      }
    });

    test('parseBookFile 按文件名分派并统一返回 ParsedEpub 结构', () async {
      final md = await parseBookFile(_u8(_mdDoc),
          fileName: '笔记.MD', fallbackTitle: 'md 文件', imageDir: 'x', inMemory: true);
      expect(md.book.title, '笔记之书');
      expect(md.book.chapters.length, 3);
      expect(md.chapterImages, isEmpty);
      expect(md.cover, isNull);

      final html = await parseBookFile(_u8(_htmlPage),
          fileName: 'page.html', fallbackTitle: '网页之书', imageDir: 'x', inMemory: true);
      expect(html.book.chapters.length, 3);

      final txt = await parseBookFile(_u8('第1章 起\n正文。'),
          fileName: 'a.txt', fallbackTitle: 'a', imageDir: 'x', inMemory: true);
      expect(txt.book.chapters.single.title, '第1章 起');

      final rtf = await parseBookFile(Uint8List.fromList(latin1.encode(_buildRtfGbk())),
          fileName: 'a.rtf', fallbackTitle: 'rtf 文件', imageDir: 'x', inMemory: true);
      expect(rtf.book.chapters.length, 2);

      expect(
        () => parseBookFile(_u8('x'),
            fileName: 'book.mobi', fallbackTitle: 'x', imageDir: 'x', inMemory: true),
        throwsA(isA<FormatException>().having((e) => e.message, 'message', contains('不支持'))),
      );
    });

    test('kSupportedFormatsLabel 列出所有格式', () {
      for (final kw in ['EPUB', 'TXT', 'HTML', 'Markdown', 'DOCX', 'FB2', 'RTF']) {
        expect(kSupportedFormatsLabel, contains(kw));
      }
    });
  });
}