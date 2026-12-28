import 'dart:typed_data';

import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

import 'encoding_detector.dart';
import 'txt_importer.dart';

/// 解析 HTML / XHTML（含另存网页、单文件 HTML 小说）：DOM 取正文块（段落 + 标题），
/// 有 ≥2 个 h1–h3 标题块时按标题切章，否则拼成纯文本走「第X章」正则 / 按字数切分。
///
/// 纯函数、无 Flutter 依赖，可在 isolate 中运行。
ParsedBook parseHtml(
  Uint8List bytes, {
  required String fallbackTitle,
  int fallbackChapterChars = 4000,
}) {
  final decoded = decodeMarkupText(bytes);
  return parseHtmlText(
    decoded.text,
    fallbackTitle: fallbackTitle,
    encoding: decoded.encoding,
    fallbackChapterChars: fallbackChapterChars,
  );
}

/// 已解码的 HTML 文本 → ParsedBook。
ParsedBook parseHtmlText(
  String source, {
  required String fallbackTitle,
  TextEncoding? encoding,
  int fallbackChapterChars = 4000,
}) {
  final doc = html_parser.parse(source);
  final collector = _BlockCollector();
  final body = doc.body;
  if (body != null) _collect(body, collector);
  collector.flush();
  var blocks = collector.blocks;
  if (blocks.isEmpty && doc.documentElement != null) {
    // 没有 <body> 的片段（极少数手工 HTML）：退而遍历根节点
    _collect(doc.documentElement!, collector);
    collector.flush();
    blocks = collector.blocks;
  }

  // 书名：中文小说站常见的 og:novel:book_name → <title> → og:title → 第一个 h1
  String? title = _metaContent(doc, const ['og:novel:book_name']);
  if (title == null) {
    final titleTag = doc.querySelector('title')?.text;
    if (titleTag != null && _clean(titleTag).isNotEmpty) title = _clean(titleTag);
  }
  title ??= _metaContent(doc, const ['og:title', 'twitter:title']);
  if (title == null) {
    for (final b in blocks) {
      if (b.headingLevel == 1 && b.text.trim().isNotEmpty) {
        title = b.text.trim();
        break;
      }
    }
  }
  final author = _metaContent(doc, const ['og:novel:author', 'author']);

  return parseBlocks(
    blocks,
    fallbackTitle: fallbackTitle,
    title: title,
    author: author,
    encoding: encoding,
    fallbackChapterChars: fallbackChapterChars,
  );
}

/// 整段丢弃的标签（连同其内容）。
const Set<String> _skipTags = <String>{
  'script',
  'style',
  'noscript',
  'template',
  'svg',
  'head',
  'iframe',
  'object',
  'embed',
  'canvas',
  'button',
  'select',
  'option',
  'input',
  'textarea',
  'audio',
  'video',
  'nav', // 站内导航 / 目录栏：不是正文
  'rt', // 注音：<ruby>漢字<rt>hàn zì</rt></ruby> 只保留汉字
  'rp',
};

/// 会另起一段的块级标签。
const Set<String> _blockTags = <String>{
  'p',
  'div',
  'section',
  'article',
  'main',
  'aside',
  'header',
  'footer',
  'blockquote',
  'pre',
  'ul',
  'ol',
  'li',
  'dl',
  'dt',
  'dd',
  'table',
  'thead',
  'tbody',
  'tfoot',
  'tr',
  'caption',
  'figure',
  'figcaption',
  'address',
  'center',
  'form',
  'fieldset',
  'details',
  'summary',
};

final RegExp _headingTag = RegExp(r'^h([1-6])$');
final RegExp _spaces = RegExp(r'[ \t\r\n\u00A0\u3000]+');

class _BlockCollector {
  final List<TextBlock> blocks = <TextBlock>[];
  final StringBuffer _buf = StringBuffer();
  int _headingLevel = 0;

  void writeText(String s) {
    if (s.isEmpty) return;
    _buf.write(s.replaceAll(_spaces, ' '));
  }

  void lineBreak() => _buf.write('\n');

  void enterHeading(int level) {
    flush();
    _headingLevel = level;
  }

  void flush() {
    final raw = _buf.toString();
    _buf.clear();
    final level = _headingLevel;
    _headingLevel = 0;
    if (raw.trim().isEmpty) return;
    for (final piece in raw.split('\n')) {
      final t = piece.replaceAll(_spaces, ' ').trim();
      if (t.isEmpty) continue;
      blocks.add(TextBlock(t, headingLevel: level));
    }
  }
}

void _collect(dom.Node node, _BlockCollector c) {
  if (node.nodeType == dom.Node.TEXT_NODE) {
    c.writeText((node as dom.Text).data);
    return;
  }
  if (node.nodeType != dom.Node.ELEMENT_NODE) return; // 注释、doctype 等
  final el = node as dom.Element;
  final tag = (el.localName ?? '').toLowerCase();
  if (_skipTags.contains(tag) || tag == 'img') return;
  if (tag == 'br') {
    c.lineBreak();
    return;
  }
  if (tag == 'hr') {
    c.flush();
    return;
  }
  final hm = _headingTag.firstMatch(tag);
  if (hm != null) {
    final level = int.parse(hm.group(1)!);
    c.enterHeading(level);
    for (final child in el.nodes) {
      _collect(child, c);
    }
    c.flush();
    return;
  }
  final isBlock = _blockTags.contains(tag);
  if (isBlock) c.flush();
  for (final child in el.nodes) {
    _collect(child, c);
  }
  if (isBlock) c.flush();
}

String _clean(String s) => s.replaceAll(_spaces, ' ').trim();

String? _metaContent(dom.Document doc, List<String> keys) {
  final wanted = keys.map((k) => k.toLowerCase()).toSet();
  for (final m in doc.querySelectorAll('meta')) {
    final key = (m.attributes['name'] ?? m.attributes['property'] ?? '')
        .trim()
        .toLowerCase();
    if (!wanted.contains(key)) continue;
    final content = m.attributes['content'];
    if (content == null) continue;
    final t = _clean(content);
    if (t.isNotEmpty) return t;
  }
  return null;
}