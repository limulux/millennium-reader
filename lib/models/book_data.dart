
import 'package:flutter/foundation.dart';

import '../layout/layout_types.dart';

/// 业务层的书籍模型，与持久化（JSON 书库文件）解耦。
///
/// 书架与阅读器只依赖它；书库记录在 [ReaderLibrary] 里编解码。
/// 这样做的收益：
///   1. 渲染/交互层可以在没有数据库的环境（web、单测、demo）里运行
///   2. 换持久化方案不需要动 UI
@immutable
class BookData {
  const BookData({
    required this.id,
    required this.title,
    required this.author,
    this.coverPath,
    this.coverBytes,
    this.totalChars = 0,
    this.lastReadChapter = 0,
    this.lastReadOffset = 0,
    this.lastReadPage = 0,
    this.hasReadingProgress = false,
    this.isLastOpened = false,
  });

  final int id;
  final String title;
  final String author;

  /// 封面图本地路径（web 下为 null，由 coverBuilder 兜底）
  final String? coverPath;
  final Uint8List? coverBytes;

  final int totalChars;

  /// 真实阅读位置：章节序号 + 章节正文的 UTF-16 字符偏移。
  final int lastReadChapter;
  final int lastReadOffset;

  /// 派生缓存：页码。旋转屏幕/改字号后会失效，仅用于 UI 展示。
  final int lastReadPage;
  final bool hasReadingProgress;
  final bool isLastOpened;

  BookData copyWith({
    int? lastReadChapter,
    int? lastReadOffset,
    int? lastReadPage,
    bool? hasReadingProgress,
    bool? isLastOpened,
    String? coverPath,
  }) =>
      BookData(
        id: id,
        title: title,
        author: author,
        coverPath: coverPath ?? this.coverPath,
        coverBytes: coverBytes,
        totalChars: totalChars,
        lastReadChapter: lastReadChapter ?? this.lastReadChapter,
        lastReadOffset: lastReadOffset ?? this.lastReadOffset,
        lastReadPage: lastReadPage ?? this.lastReadPage,
        hasReadingProgress: hasReadingProgress ?? this.hasReadingProgress,
        isLastOpened: isLastOpened ?? this.isLastOpened,
      );
}

/// 业务层的章节模型。
@immutable
class ChapterData {
  const ChapterData({
    required this.index,
    required this.title,
    required this.content,
    this.images = const <InlineImage>[],
  });

  final int index;
  final String title;
  final String content;
  final List<InlineImage> images;
}
