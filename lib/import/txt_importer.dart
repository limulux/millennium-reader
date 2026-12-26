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
  final text = _normalize(decoded.text);

  final chapters =
      _splitByHeading(text) ?? _splitByLength(text, fallbackChapterChars);

  final totalChars = chapters.fold<int>(0, (sum, c) => sum + c.content.length);

  return ParsedBook(
    title: _guessTitle(text) ?? fallbackTitle,
    author: '',
    chapters: chapters,
    totalChars: totalChars,
    encoding: decoded.encoding,
  );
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
