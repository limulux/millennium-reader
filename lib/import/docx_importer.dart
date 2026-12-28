import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import 'encoding_detector.dart';
import 'txt_importer.dart';

/// 解析 DOCX（Word 2007+，ZIP + XML）：读 `word/document.xml` 的段落文字，
/// 识别 `标题 N` / `Heading N` 样式或大纲级别作为章节标题；没有标题样式时
/// 拼成纯文本走「第X章」正则 / 按字数切分。书名、作者取 `docProps/core.xml`。
///
/// 只取文字，不导入图片。纯函数、无 Flutter 依赖，可在 isolate 中运行。
ParsedBook parseDocx(
  Uint8List bytes, {
  required String fallbackTitle,
  int fallbackChapterChars = 4000,
}) {
  final Archive archive;
  try {
    archive = ZipDecoder().decodeBytes(bytes);
  } catch (_) {
    throw const FormatException('不是有效的 DOCX 文件（无法解开 ZIP 容器）');
  }
  final files = <String, ArchiveFile>{
    for (final f in archive.files)
      if (f.isFile) _normZipName(f.name): f,
  };
  final docFile = files['word/document.xml'];
  if (docFile == null) {
    throw const FormatException('DOCX 缺少 word/document.xml');
  }

  final docDecoded = decodeMarkupText(_archiveBytes(docFile));
  final XmlDocument doc;
  try {
    doc = XmlDocument.parse(docDecoded.text);
  } catch (_) {
    throw const FormatException('DOCX 正文 XML 解析失败');
  }

  // styles.xml：styleId → 样式名（中文版 Word 的 styleId 常是 "1"、"2"，
  // 只有对照 styles.xml 的 w:name="heading 1" 才知道是几级标题）
  final styles = <String, String>{};
  final stylesFile = files['word/styles.xml'];
  if (stylesFile != null) {
    try {
      final sd = XmlDocument.parse(decodeMarkupText(_archiveBytes(stylesFile)).text);
      for (final st in sd.findAllElements('style', namespace: '*')) {
        final id = _attr(st, 'styleId');
        final nameEl = st.childElements
            .where((e) => e.name.local == 'name')
            .toList();
        final name = nameEl.isEmpty ? null : _attr(nameEl.first, 'val');
        if (id != null && name != null) styles[id] = name.trim().toLowerCase();
      }
    } catch (_) {
      // styles.xml 坏了不影响正文导入
    }
  }

  // 书名 / 作者
  String? title;
  String? author;
  final coreFile = files['docprops/core.xml'];
  if (coreFile != null) {
    try {
      final core = XmlDocument.parse(decodeMarkupText(_archiveBytes(coreFile)).text);
      String? pick(String local) {
        final els = core.findAllElements(local, namespace: '*').toList();
        if (els.isEmpty) return null;
        final t = els.first.innerText.replaceAll(RegExp(r'\s+'), ' ').trim();
        return t.isEmpty ? null : t;
      }

      title = pick('title');
      author = pick('creator');
    } catch (_) {
      // 元数据坏了不影响正文
    }
  }

  final blocks = <TextBlock>[];
  final bodyEls = doc.findAllElements('body', namespace: '*').toList();
  final source = bodyEls.isNotEmpty ? bodyEls.first : doc.rootElement;
  for (final p in source.findAllElements('p', namespace: '*')) {
    final sb = StringBuffer();
    _collectParagraphText(p, sb);
    final raw = sb.toString();
    if (raw.trim().isEmpty) continue;
    final level = _headingLevel(p, styles);
    for (final line in raw.split('\n')) {
      final t = line.replaceAll(RegExp(r'[ \t\r\n\u00A0\u3000]+'), ' ').trim();
      if (t.isEmpty) continue;
      blocks.add(TextBlock(t, headingLevel: level));
    }
  }

  return parseBlocks(
    blocks,
    fallbackTitle: fallbackTitle,
    title: title,
    author: author,
    encoding: docDecoded.encoding,
    fallbackChapterChars: fallbackChapterChars,
  );
}

String _normZipName(String name) => name.replaceAll('\\', '/').toLowerCase();

Uint8List _archiveBytes(ArchiveFile file) {
  final content = file.content;
  if (content is Uint8List) return content;
  if (content is List<int>) return Uint8List.fromList(content);
  return Uint8List(0);
}

/// 收集一个 `w:p` 里的可见文字：w:t 文字、w:tab → 空格、w:br / w:cr → 换行；
/// 跳过修订删除的 delText、域代码 instrText、嵌套段落（文本框里的 w:p 由外层循环另收）。
void _collectParagraphText(XmlElement el, StringBuffer sb) {
  for (final child in el.childElements) {
    final name = child.name.local;
    switch (name) {
      case 'p':
      case 'pPr':
      case 'rPr':
      case 'del':
      case 'moveFrom':
      case 'delText':
      case 'instrText':
        continue;
      case 't':
        sb.write(child.innerText);
        break;
      case 'tab':
        sb.write(' ');
        break;
      case 'br':
      case 'cr':
        sb.write('\n');
        break;
      default:
        _collectParagraphText(child, sb);
    }
  }
}

int _headingLevel(XmlElement p, Map<String, String> styles) {
  final pPrs = p.childElements.where((e) => e.name.local == 'pPr').toList();
  if (pPrs.isEmpty) return 0;
  final pPr = pPrs.first;

  // 大纲级别（0 开始，0 = 1 级标题）
  final outlines =
      pPr.childElements.where((e) => e.name.local == 'outlineLvl').toList();
  if (outlines.isNotEmpty) {
    final v = int.tryParse(_attr(outlines.first, 'val') ?? '');
    if (v != null && v >= 0 && v <= 5) return v + 1;
  }

  final styleEls =
      pPr.childElements.where((e) => e.name.local == 'pStyle').toList();
  if (styleEls.isEmpty) return 0;
  final styleId = _attr(styleEls.first, 'val');
  if (styleId == null) return 0;
  final name = (styles[styleId] ?? styleId).trim().toLowerCase();
  final hm = RegExp(r'^(?:heading|标题)\s*([1-6])$').firstMatch(name);
  if (hm != null) return int.parse(hm.group(1)!);
  final hm2 = RegExp(r'^heading([1-6])$').firstMatch(styleId.trim().toLowerCase());
  if (hm2 != null) return int.parse(hm2.group(1)!);
  if (name == 'title' || name == '标题') return 1;
  return 0;
}

/// 按属性的本地名取值。DOCX 里的属性都带 `w:` 前缀（`w:val`），
/// `XmlElement.getAttribute('val')` 只认无前缀的属性名，会拿到 null。
String? _attr(XmlElement el, String local) {
  for (final a in el.attributes) {
    if (a.name.local == local) return a.value;
  }
  return null;
}