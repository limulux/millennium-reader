import 'dart:typed_data';

import 'encoding_detector.dart';
import 'html_entities.dart';
import 'txt_importer.dart';

/// 解析 Markdown（.md / .markdown）：去掉标记符号保留正文。
///
/// 规则：
/// - `#`–`######` 标题、Setext 标题（`===` / `---` 下划线）→ 标题块；
///   只有一个 `#` 一级标题且在开头时当作书名，其余 1–3 级标题块用于切章；
/// - 围栏代码块（``` / ~~~）里的 `#` 不当标题；
/// - 开头 YAML front matter 的 `title:` / `author:` 用作书名、作者；
/// - 图片 / 链接 / 强调 / 行内代码 / 引用 / 列表符号 / 表格竖线 / 内嵌 HTML 标签清理掉，
///   HTML 实体解成字符；没有标题块时按「第X章」正则 / 按字数切分（同 TXT）。
ParsedBook parseMarkdown(
  Uint8List bytes, {
  required String fallbackTitle,
  int fallbackChapterChars = 4000,
}) {
  final decoded = decodeText(bytes);
  return parseMarkdownText(
    decoded.text,
    fallbackTitle: fallbackTitle,
    encoding: decoded.encoding,
    fallbackChapterChars: fallbackChapterChars,
  );
}

/// 已解码的 Markdown 文本 → ParsedBook。
ParsedBook parseMarkdownText(
  String source, {
  required String fallbackTitle,
  TextEncoding? encoding,
  int fallbackChapterChars = 4000,
}) {
  var text = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  // HTML 注释整段去掉
  text = text.replaceAll(RegExp(r'<!--.*?-->', dotAll: true), '');
  final lines = text.split('\n');

  String? fmTitle;
  String? fmAuthor;
  var start = 0;
  // YAML front matter：首行 --- ，到下一个 --- / ... 为止
  if (lines.isNotEmpty && lines.first.trim() == '---') {
    var end = -1;
    for (var k = 1; k < lines.length && k < 80; k++) {
      final t = lines[k].trim();
      if (t == '---' || t == '...') {
        end = k;
        break;
      }
    }
    if (end > 0) {
      for (var k = 1; k < end; k++) {
        final m = RegExp(r'^([A-Za-z_][A-Za-z0-9_-]*)\s*:\s*(.*)$').firstMatch(lines[k]);
        if (m == null) continue;
        final key = m.group(1)!.toLowerCase();
        final value = _unquote(m.group(2)!.trim());
        if (value.isEmpty) continue;
        if (key == 'title') fmTitle ??= value;
        if (key == 'author' || key == 'authors') fmAuthor ??= value;
      }
      start = end + 1;
    }
  }

  final blocks = <TextBlock>[];
  var inFence = false;
  String? fenceChar;
  final atx = RegExp(r'^(#{1,6})(?:\s+|$)(.*)$');
  final setextUnderline = RegExp(r'^([=-])\1{1,}\s*$');
  final hr = RegExp(r'^([-*_])(?:\s*\1){2,}$');
  final listMarker = RegExp(r'^(?:[-*+]|\d{1,9}[.)])\s+');
  final taskMarker = RegExp(r'^\[[ xX]\]\s*');
  final tableSep = RegExp(r'^\|?\s*:?-{2,}:?\s*(?:\|\s*:?-{2,}:?\s*)+\|?$');
  final linkDef = RegExp(r'^\[[^\]]+\]:\s+\S+');

  for (var i = start; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trim();

    // 围栏代码块：开合标记本身不算正文
    final fence = RegExp(r'^(`{3,}|~{3,})').firstMatch(trimmed);
    if (fence != null && (fenceChar == null || fence.group(1)![0] == fenceChar)) {
      if (fenceChar == null) {
        fenceChar = fence.group(1)![0];
        inFence = true;
      } else {
        fenceChar = null;
        inFence = false;
      }
      continue;
    }
    if (inFence) {
      if (trimmed.isNotEmpty) blocks.add(TextBlock(_stripInline(trimmed)));
      continue;
    }
    if (trimmed.isEmpty) continue;
    if (linkDef.hasMatch(trimmed)) continue; // [id]: http://... 引用定义

    // Setext 标题：本行 + 下一行全是 === 或 ---
    if (i + 1 < lines.length && !trimmed.startsWith('|')) {
      final under = setextUnderline.firstMatch(lines[i + 1].trim());
      if (under != null && !hr.hasMatch(trimmed) && !listMarker.hasMatch(trimmed)) {
        final level = under.group(1) == '=' ? 1 : 2;
        final t = _stripInline(trimmed);
        if (t.isNotEmpty) blocks.add(TextBlock(t, headingLevel: level));
        i++;
        continue;
      }
    }

    // ATX 标题
    final hm = atx.firstMatch(trimmed);
    if (hm != null) {
      final level = hm.group(1)!.length;
      var t = hm.group(2)!.trim();
      // 去掉结尾的 ###
      t = t.replaceFirst(RegExp(r'\s*#+\s*$'), '');
      final clean = _stripInline(t);
      if (clean.isNotEmpty) blocks.add(TextBlock(clean, headingLevel: level));
      continue;
    }

    if (hr.hasMatch(trimmed)) continue; // 分隔线
    if (tableSep.hasMatch(trimmed)) continue; // 表格分隔行

    var content = trimmed;
    // 引用块前缀（可能嵌套）
    while (content.startsWith('>')) {
      content = content.substring(1).trimLeft();
    }
    if (content.isEmpty) continue;
    // 列表 / 任务列表符号
    content = content.replaceFirst(listMarker, '');
    content = content.replaceFirst(taskMarker, '');
    // 表格行：去掉首尾竖线，单元格之间用空格
    if (content.startsWith('|') && content.endsWith('|') && content.length > 1) {
      content = content.substring(1, content.length - 1).replaceAll('|', ' ');
    }
    final clean = _stripInline(content);
    if (clean.isNotEmpty) blocks.add(TextBlock(clean));
  }

  var title = fmTitle;
  final String? author = fmAuthor;

  // 只有一个一级标题、且就是第一个块 → 当书名，不参与切章；
  // 有多个一级标题时不猜书名，全部保留为章节标题
  final h1Index = <int>[
    for (var k = 0; k < blocks.length; k++)
      if (blocks[k].headingLevel == 1) k,
  ];
  if (h1Index.length == 1 && h1Index.first == 0) {
    // 注意：h1 块无论 front matter 有没有 title 都要从正文块里移走
    final h1Text = blocks.removeAt(0).text;
    title ??= h1Text;
  }
  // 4–6 级标题只当普通段落（不切章）
  final normalized = <TextBlock>[
    for (final b in blocks)
      b.headingLevel >= 4 ? TextBlock(b.text) : b,
  ];

  return parseBlocks(
    normalized,
    fallbackTitle: fallbackTitle,
    title: title,
    author: author,
    encoding: encoding,
    fallbackChapterChars: fallbackChapterChars,
  );
}

String _unquote(String s) {
  if (s.length >= 2 &&
      ((s.startsWith('"') && s.endsWith('"')) ||
          (s.startsWith("'") && s.endsWith("'")))) {
    return s.substring(1, s.length - 1).trim();
  }
  return s;
}

/// 去行内 Markdown 标记，保留可读文字。
String _stripInline(String s) {
  var t = s;
  // 图片 ![alt](url) → alt
  t = t.replaceAllMapped(RegExp(r'!\[([^\]]*)\]\([^)]*\)'), (m) => m.group(1) ?? '');
  // 链接 [text](url) / [text][ref] → text
  t = t.replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!);
  t = t.replaceAllMapped(RegExp(r'\[([^\]]+)\]\[[^\]]*\]'), (m) => m.group(1)!);
  // 脚注引用 [^1]
  t = t.replaceAll(RegExp(r'\[\^[^\]]+\]'), '');
  // 强调 / 删除线 / 行内代码
  t = t.replaceAll('**', '').replaceAll('__', '').replaceAll('~~', '');
  t = t.replaceAll(RegExp(r'`+'), '');
  t = t.replaceAll('*', '');
  // 下划线斜体：只去单词边界的 _，保留 snake_case 里的 _
  t = t.replaceAll(RegExp(r'(?<![A-Za-z0-9])_+|_+(?![A-Za-z0-9])'), '');
  // 内嵌 HTML 标签
  t = t.replaceAll(RegExp(r'</?[A-Za-z][^>]*>'), '');
  t = decodeHtmlEntities(t);
  t = t.replaceAll(RegExp(r'[ \t\u00A0\u3000]+'), ' ').trim();
  return t;
}