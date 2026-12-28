import 'dart:typed_data';

import 'encoding_detector.dart';

/// 章节草稿（尚未落库）。
class ChapterDraft {
  const ChapterDraft({
    required this.index,
    required this.title,
    required this.content,
  });

  final int index;
  final String title;
  final String content;
}

/// 导入解析结果。
class ParsedBook {
  const ParsedBook({
    required this.title,
    required this.author,
    required this.chapters,
    required this.totalChars,
    this.encoding,
  });

  final String title;
  final String author;
  final List<ChapterDraft> chapters;
  final int totalChars;
  final TextEncoding? encoding;
}

/// 章节标题正则。
///
/// 覆盖：第X章/回/节/卷/集/部/篇（中文数字或阿拉伯数字），
/// 以及楔子/序章/序言/尾声/后记这类无编号章节。
final RegExp kChapterPattern = RegExp(
  r'^[ \t　]*(第[零一二三四五六七八九十百千万两0-9]{1,8}[章回节卷集部篇]'
  r'(?:[ \t　：:．.].{0,24})?)'
  r'[ \t　]*$',
  multiLine: true,
);

final RegExp _extraChapterPattern = RegExp(
  r'^[ \t　]*(楔子|序章|序言|序幕|尾声|后记|终章)[ \t　]*$',
  multiLine: true,
);

/// 解析 TXT：自动编码 + 按「第X章」切章，无章节则按字数切分。
///
/// 纯函数、无 Flutter 依赖，可在 isolate 中运行。
ParsedBook parseTxt(
  Uint8List bytes, {
  required String fallbackTitle,
  int fallbackChapterChars = 4000,
}) {
  final decoded = decodeText(bytes);
  return parsePlainText(
    decoded.text,
    fallbackTitle: fallbackTitle,
    fallbackChapterChars: fallbackChapterChars,
    encoding: decoded.encoding,
  );
}

/// 把已经解码好的纯文本切成章节（TXT，以及 HTML / Markdown / DOCX / RTF
/// 转成纯文本后的共用出口）。
ParsedBook parsePlainText(
  String raw, {
  required String fallbackTitle,
  String? title,
  String? author,
  TextEncoding? encoding,
  int fallbackChapterChars = 4000,
}) {
  final text = _normalize(raw);

  final chapters =
      _splitByHeading(text) ?? _splitByLength(text, fallbackChapterChars);

  final totalChars = chapters.fold<int>(0, (sum, c) => sum + c.content.length);
  final fixedTitle = title?.trim() ?? '';

  return ParsedBook(
    title: fixedTitle.isNotEmpty ? fixedTitle : (_guessTitle(text) ?? fallbackTitle),
    author: (author ?? '').trim(),
    chapters: chapters,
    totalChars: totalChars,
    encoding: encoding,
  );
}

/// 段落 / 标题块：HTML、Markdown、DOCX 解析出来的中间结果。
class TextBlock {
  const TextBlock(this.text, {this.headingLevel = 0});

  final String text;

  /// 0 = 正文段落；1–6 = 1–6 级标题。
  final int headingLevel;
}

/// 把块序列组装成书。
///
/// - 有 ≥2 个 1–3 级标题块 → 按标题块切章（第一个标题前的内容作「前言」）；
/// - 否则拼成纯文本，走 [parsePlainText] 的「第X章」正则 / 按字数切分。
ParsedBook parseBlocks(
  List<TextBlock> blocks, {
  required String fallbackTitle,
  String? title,
  String? author,
  TextEncoding? encoding,
  int fallbackChapterChars = 4000,
}) {
  final headingCount = blocks
      .where((b) => b.headingLevel >= 1 && b.headingLevel <= 3)
      .length;
  List<ChapterDraft>? split;
  if (headingCount >= 2) {
    split = _splitByBlocks(blocks);
  } else if (headingCount == 1) {
    // 只有一个标题块：如果拼出来的文本里能按「第X章」切出多章，就走文本切分；
    // 否则（单节的 FB2、只有一个 <h1> 的短网页等）这个唯一标题就作章节标题。
    final plain = blocks.map((b) => b.text).join('\n');
    final byHeading = _splitByHeading(_normalize(plain));
    if (byHeading != null && byHeading.length >= 2) {
      split = null;
    } else {
      split = _splitByBlocks(blocks, allowSingle: true);
    }
  }
  if (split == null) {
    return parsePlainText(
      blocks.map((b) => b.text).join('\n'),
      fallbackTitle: fallbackTitle,
      title: title,
      author: author,
      encoding: encoding,
      fallbackChapterChars: fallbackChapterChars,
    );
  }
  final totalChars = split.fold<int>(0, (sum, c) => sum + c.content.length);
  final fixedTitle = title?.trim() ?? '';
  return ParsedBook(
    title: fixedTitle.isNotEmpty ? fixedTitle : fallbackTitle,
    author: (author ?? '').trim(),
    chapters: split,
    totalChars: totalChars,
    encoding: encoding,
  );
}

/// 按「1–3 级标题块」切章。默认要求 ≥2 个标题块；[allowSingle] 时唯一标题也成章。
List<ChapterDraft>? _splitByBlocks(List<TextBlock> blocks,
    {bool allowSingle = false}) {
  bool isHeading(TextBlock b) => b.headingLevel >= 1 && b.headingLevel <= 3;
  final headingCount = blocks.where(isHeading).length;
  if (headingCount < 2 && !(allowSingle && headingCount == 1)) return null;

  final chapters = <ChapterDraft>[];
  final firstHeading = blocks.indexWhere(isHeading);
  final preface = blocks
      .sublist(0, firstHeading)
      .map((b) => b.text.trim())
      .where((t) => t.isNotEmpty)
      .join('\n')
      .trim();
  if (preface.isNotEmpty) {
    chapters.add(ChapterDraft(index: 0, title: '前言', content: preface));
  }

  var i = firstHeading;
  while (i < blocks.length) {
    final heading = blocks[i];
    final buf = StringBuffer();
    var j = i + 1;
    while (j < blocks.length && !isHeading(blocks[j])) {
      final t = blocks[j].text.trim();
      if (t.isNotEmpty) {
        if (buf.isNotEmpty) buf.write('\n');
        buf.write(t);
      }
      j++;
    }
    final title = heading.text.trim();
    chapters.add(ChapterDraft(
      index: chapters.length,
      title: title.isEmpty ? '第 ${chapters.length + 1} 章' : title,
      content: buf.toString(),
    ));
    i = j;
  }
  return chapters.isEmpty ? null : chapters;
}

/// 统一换行、去掉 BOM 残留与多余空行。
String _normalize(String raw) {
  var s = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  s = s.replaceAll('\u0000', '');
  // 连续 3 个以上空行压成 2 个
  s = s.replaceAll(RegExp(r'\n{3,}'), '\n\n');
  return s;
}

/// 按章节标题切分。找不到任何标题时返回 null。
List<ChapterDraft>? _splitByHeading(String text) {
  final matches = <RegExpMatch>[
    ...kChapterPattern.allMatches(text),
    ..._extraChapterPattern.allMatches(text),
  ]..sort((a, b) => a.start.compareTo(b.start));

  if (matches.isEmpty) return null;

  final chapters = <ChapterDraft>[];
  // 第一个标题之前的内容作为「前言」
  final first = matches.first;
  if (first.start > 0) {
    final preface = text.substring(0, first.start).trim();
    if (preface.isNotEmpty) {
      chapters.add(ChapterDraft(index: 0, title: '前言', content: preface));
    }
  }

  for (var i = 0; i < matches.length; i++) {
    final m = matches[i];
    final title = (m.group(1) ?? '').trim();
    final start = m.end;
    final end = i + 1 < matches.length ? matches[i + 1].start : text.length;
    final content = text.substring(start, end).trim();
    if (title.isEmpty && content.isEmpty) continue;
    chapters.add(ChapterDraft(
      index: chapters.length,
      title: title.isEmpty ? '第 ${chapters.length + 1} 章' : title,
      content: content,
    ));
  }

  return chapters.isEmpty ? null : chapters;
}

/// 无章节信息时按字数切分，切点落在段落边界上（不把段落劈成两半）。
List<ChapterDraft> _splitByLength(String text, int chapterChars) {
  final paragraphs = text.split('\n');
  final chapters = <ChapterDraft>[];
  final buffer = StringBuffer();

  void flush() {
    final content = buffer.toString().trim();
    if (content.isEmpty) return;
    chapters.add(ChapterDraft(
      index: chapters.length,
      title: '第 ${chapters.length + 1} 节',
      content: content,
    ));
    buffer.clear();
  }

  for (final p in paragraphs) {
    if (buffer.length + p.length > chapterChars && buffer.isNotEmpty) {
      flush();
    }
    buffer.writeln(p);
  }
  flush();

  if (chapters.isEmpty) {
    chapters.add(const ChapterDraft(index: 0, title: '正文', content: ''));
  }
  return chapters;
}

/// 猜测书名：取前几行里最像标题的一行。
String? _guessTitle(String text) {
  for (final line in text.split('\n').take(8)) {
    final t = line.trim();
    if (t.isEmpty) continue;
    if (t.length > 40) return null; // 太长，不像书名
    if (kChapterPattern.hasMatch(t)) return null;
    return t;
  }
  return null;
}
