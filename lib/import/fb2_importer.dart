import 'dart:typed_data';

import 'package:xml/xml.dart';

import 'encoding_detector.dart';
import 'txt_importer.dart';

/// 解析 FictionBook 2（.fb2，XML）：书名 / 作者取 `<title-info>`，
/// `<body>` 里的 `<section>` 的 `<title>` 作章节标题，`<p>` / `<v>` / `<subtitle>`
/// 作正文段落；正文里没有标题时按「第X章」正则 / 按字数切分。
///
/// 支持声明的 UTF-8 / UTF-16 / GBK / Windows-1251 等编码（见 decodeMarkupText）。
/// 不导入图片。纯函数、无 Flutter 依赖，可在 isolate 中运行。
ParsedBook parseFb2(
  Uint8List bytes, {
  required String fallbackTitle,
  int fallbackChapterChars = 4000,
}) {
  final decoded = decodeMarkupText(bytes);
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(decoded.text);
  } catch (_) {
    throw const FormatException('不是有效的 FB2 文件（XML 解析失败）');
  }
  if (doc.rootElement.name.local.toLowerCase() != 'fictionbook') {
    throw const FormatException('不是 FB2 文件（根元素不是 FictionBook）');
  }

  String? title;
  var author = '';
  final titleInfos = doc.findAllElements('title-info', namespace: '*').toList();
  if (titleInfos.isNotEmpty) {
    final info = titleInfos.first;
    final btEls = info.findAllElements('book-title', namespace: '*').toList();
    if (btEls.isNotEmpty) {
      final bt = btEls.first.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (bt.isNotEmpty) title = bt;
    }
    final authors = <String>[];
    for (final a in info.childElements.where((e) => e.name.local == 'author')) {
      String part(String n) {
        final els = a.childElements.where((e) => e.name.local == n).toList();
        return els.isEmpty ? '' : els.first.innerText.trim();
      }

      final full = [part('first-name'), part('middle-name'), part('last-name')]
          .where((s) => s.isNotEmpty)
          .join(' ');
      if (full.isNotEmpty) {
        authors.add(full);
      } else {
        final nick = part('nickname');
        if (nick.isNotEmpty) authors.add(nick);
      }
    }
    author = authors.join('、');
  }

  final blocks = <TextBlock>[];
  final bodies = doc.rootElement.childElements
      .where((e) => e.name.local == 'body')
      .toList();
  for (final body in bodies) {
    final bodyName = (body.getAttribute('name') ?? '').trim();
    final isNotes = bodyName.isNotEmpty; // notes / comments 等附注 body
    for (final child in body.childElements) {
      final name = child.name.local;
      // 主 body 的 <title> 通常就是书名，跳过，不把它当正文
      if (name == 'title' && !isNotes) continue;
      _collectFb2(child, blocks);
    }
  }

  return parseBlocks(
    blocks,
    fallbackTitle: fallbackTitle,
    title: title,
    author: author,
    encoding: decoded.encoding,
    fallbackChapterChars: fallbackChapterChars,
  );
}

void _collectFb2(XmlElement el, List<TextBlock> blocks) {
  final name = el.name.local;
  switch (name) {
    case 'title':
      final t = el
          .findAllElements('p', namespace: '*')
          .map((e) => e.innerText.replaceAll(RegExp(r'\s+'), ' ').trim())
          .where((s) => s.isNotEmpty)
          .join(' ');
      if (t.isNotEmpty) blocks.add(TextBlock(t, headingLevel: 1));
      return;
    case 'subtitle':
      // 段落小标题（不是章节），按普通段落收进正文
      final t = el.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty) blocks.add(TextBlock(t));
      return;
    case 'p':
    case 'text-author':
      final t = el.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
      if (t.isNotEmpty) blocks.add(TextBlock(t));
      return;
    case 'v': // 诗歌的一行
      final t = el.innerText.trim();
      if (t.isNotEmpty) blocks.add(TextBlock(t));
      return;
    case 'image':
    case 'binary':
    case 'empty-line':
    case 'date':
      return;
    default:
      for (final child in el.childElements) {
        _collectFb2(child, blocks);
      }
  }
}