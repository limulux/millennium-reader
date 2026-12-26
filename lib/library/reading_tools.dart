import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/book_data.dart';

class ReadingLocation {
  const ReadingLocation(this.chapter, this.offset, this.label);
  final int chapter, offset;
  final String label;

  Map<String, Object> toJson() =>
      {'chapter': chapter, 'offset': offset, 'label': label};
  factory ReadingLocation.fromJson(Map<String, dynamic> json) =>
      ReadingLocation(json['chapter'] as int, json['offset'] as int,
          json['label'] as String);
}

final RegExp _whitespace = RegExp(r'\s+');

bool _isLowSurrogate(int unit) => unit >= 0xDC00 && unit <= 0xDFFF;

/// 估算全书阅读进度，口径与阅读器内一致：按章节字符数加权。
///
/// [chapterIndex] 是章节的 [ChapterData.index]（不一定等于它在列表里的下标）。
/// 进度只把已读章节的字符数计入分子，分母是全书字符数，不会重复计入偏移。
double estimateReadingProgress(
  List<ChapterData> chapters, {
  required int chapterIndex,
  required int offset,
}) {
  if (chapters.isEmpty) return 0;
  var total = 0;
  for (final chapter in chapters) {
    total += chapter.content.isEmpty ? 1 : chapter.content.length;
  }
  if (total <= 0) return 0;
  var position = chapters.indexWhere((c) => c.index == chapterIndex);
  if (position < 0) position = chapterIndex.clamp(0, chapters.length - 1);
  var before = 0;
  for (var i = 0; i < position; i++) {
    before += chapters[i].content.isEmpty ? 1 : chapters[i].content.length;
  }
  final length = chapters[position].content.length;
  final chars = before + offset.clamp(0, length);
  return (chars / total).clamp(0.0, 1.0);
}

/// Search offsets refer to the original chapter text, so they survive reflow.
List<ReadingLocation> searchChapters(List<ChapterData> chapters, String query,
    {int limit = 100}) {
  final term = query.trim();
  if (term.isEmpty || limit <= 0) return const [];
  final pattern = RegExp(RegExp.escape(term), caseSensitive: false);
  final results = <ReadingLocation>[];
  for (var i = 0; i < chapters.length; i++) {
    final chapter = chapters[i];
    final content = chapter.content;
    if (content.isEmpty) continue;
    for (final match in pattern.allMatches(content)) {
      var start = match.start - 18;
      if (start < 0) start = 0;
      var end = match.end + 28;
      if (end > content.length) end = content.length;
      // 摘要按 UTF-16 下标截取时不要劈开代理对（emoji、罕用汉字），
      // 否则会截出半个字符，在结果里显示成乱码。
      if (start > 0 && _isLowSurrogate(content.codeUnitAt(start))) start--;
      if (end < content.length && _isLowSurrogate(content.codeUnitAt(end))) {
        end++;
      }
      results.add(ReadingLocation(
          i,
          match.start,
          content.substring(start, end).replaceAll(_whitespace, ' ')));
      if (results.length >= limit) return results;
    }
  }
  return results;
}

class ReadingToolsStore {
  static String _key(int book) => 'reader.bookmarks.v1.$book';
  Future<List<ReadingLocation>> bookmarks(int book) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_key(book));
    if (raw == null) return [];
    return (jsonDecode(raw) as List<dynamic>)
        .map((v) => ReadingLocation.fromJson(v as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveBookmarks(int book, List<ReadingLocation> values) async {
    final prefs = await SharedPreferences.getInstance();
    if (!await prefs.setString(
        _key(book), jsonEncode(values.map((v) => v.toJson()).toList()))) {
      throw StateError('书签保存失败');
    }
  }

  Future<Set<int>> archived() async => ((await SharedPreferences.getInstance())
              .getStringList('reader.archived.v1') ??
          [])
      .map(int.tryParse)
      .whereType<int>()
      .toSet();

  Future<void> saveArchived(Set<int> ids) async {
    final prefs = await SharedPreferences.getInstance();
    // 全部放回（空集）时直接移除记录：某些平台对空列表的写入不可靠，
    // 移除后再读取会得到默认的空集合。
    if (ids.isEmpty) {
      if (!await prefs.remove('reader.archived.v1')) {
        throw StateError('书库整理失败');
      }
      return;
    }
    if (!await prefs.setStringList(
        'reader.archived.v1', ids.map((v) => '$v').toList())) {
      throw StateError('书库整理失败');
    }
  }
}
