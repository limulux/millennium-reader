import 'dart:ui' show Size;

import 'package:flutter/foundation.dart';

import '../theme/book_theme.dart';
import 'layout_types.dart';
import 'paginator.dart';

/// 分页缓存 key：(书籍 id, 章节序号, 字号/版式签名, 屏幕尺寸)。
///
/// 尺寸变化（旋转屏幕）时 key 自然变化 → 触发重算，旧条目靠 LRU 淘汰，
/// 不需要显式失效逻辑。
@immutable
class LayoutKey {
  const LayoutKey({
    required this.bookId,
    required this.chapterIndex,
    required this.pageSize,
    required this.signature,
  });

  final int bookId;
  final int chapterIndex;
  final Size pageSize;
  final String signature;

  factory LayoutKey.of({
    required int bookId,
    required int chapterIndex,
    required Size pageSize,
    required BookTheme theme,
    required bool applyChapterTitleSpacing,
  }) =>
      LayoutKey(
        bookId: bookId,
        chapterIndex: chapterIndex,
        pageSize: pageSize,
        signature: '${theme.layoutSignature}|$applyChapterTitleSpacing',
      );

  @override
  bool operator ==(Object other) =>
      other is LayoutKey &&
      other.bookId == bookId &&
      other.chapterIndex == chapterIndex &&
      other.pageSize == pageSize &&
      other.signature == signature;

  @override
  int get hashCode => Object.hash(
      bookId, chapterIndex, pageSize.width, pageSize.height, signature);
}

/// LRU 分页缓存。
///
/// 容量按「一屏 2 页 + 预取 2 章」估，24 页足够；页对象含全部行信息，
/// 每页约几 KB，24 页 < 1MB。
class LayoutCache {
  LayoutCache({this.capacity = 24});

  final int capacity;

  /// LinkedHashMap 保持插入顺序，命中时移到尾部即 LRU。
  final Map<LayoutKey, List<PageLayout>> _map = <LayoutKey, List<PageLayout>>{};

  List<PageLayout>? get(LayoutKey key) {
    final hit = _map.remove(key);
    if (hit == null) return null;
    _map[key] = hit;
    return hit;
  }

  void put(LayoutKey key, List<PageLayout> pages) {
    _map.remove(key);
    _map[key] = pages;
    while (_map.length > capacity) {
      _map.remove(_map.keys.first);
    }
  }

  void invalidateBook(int bookId) =>
      _map.removeWhere((key, _) => key.bookId == bookId);

  void clear() => _map.clear();

  int get length => _map.length;
}

/// 分页入口：带缓存。阅读器只通过它拿分页结果。
class LayoutService {
  LayoutService({LayoutCache? cache}) : _cache = cache ?? LayoutCache();

  final LayoutCache _cache;
  final Map<LayoutKey, Future<List<PageLayout>>> _pending = {};

  List<PageLayout>? cached(
          {required int bookId,
          required int chapterIndex,
          required Size pageSize,
          required BookTheme theme,
          required bool applyChapterTitleSpacing}) =>
      _cache.get(LayoutKey.of(
          bookId: bookId,
          chapterIndex: chapterIndex,
          pageSize: pageSize,
          theme: theme,
          applyChapterTitleSpacing: applyChapterTitleSpacing));

  /// Yields between batches on the UI isolate to retain the exact same fonts.
  Future<List<PageLayout>> paginateCooperatively(
      {required int bookId,
      required int chapterIndex,
      required String chapterTitle,
      required String content,
      required Size pageSize,
      required BookTheme theme,
      List<InlineImage> images = const [],
      bool applyChapterTitleSpacing = true}) {
    final key = LayoutKey.of(
        bookId: bookId,
        chapterIndex: chapterIndex,
        pageSize: pageSize,
        theme: theme,
        applyChapterTitleSpacing: applyChapterTitleSpacing);
    final hit = _cache.get(key);
    if (hit != null) return Future.value(hit);
    return _pending.putIfAbsent(key, () async {
      await Future<void>.delayed(Duration.zero);
      try {
        final pages = <PageLayout>[];
        final clock = Stopwatch()..start();
        for (final _
            in Paginator(theme: theme, pageSize: pageSize).paginateSteps(
          chapterTitle: chapterTitle,
          content: content,
          images: images,
          applyChapterTitleSpacing: applyChapterTitleSpacing,
          result: pages,
        )) {
          if (clock.elapsedMicroseconds >= 4000) {
            await Future<void>.delayed(Duration.zero);
            clock.reset();
          }
        }
        final result = List<PageLayout>.unmodifiable(pages);
        _cache.put(key, result);
        return result;
      } finally {
        _pending.remove(key);
      }
    });
  }

  /// 命中缓存直接返回，否则同步分页并写入缓存。
  ///
  /// 大章节（> 5 万字）应改用 [paginateInBackground]，在 isolate 里跑，
  /// 避免阻塞 UI 线程。
  List<PageLayout> paginate({
    required int bookId,
    required int chapterIndex,
    required String chapterTitle,
    required String content,
    required Size pageSize,
    required BookTheme theme,
    List<InlineImage> images = const <InlineImage>[],
    bool applyChapterTitleSpacing = true,
  }) {
    final key = LayoutKey.of(
      bookId: bookId,
      chapterIndex: chapterIndex,
      pageSize: pageSize,
      theme: theme,
      applyChapterTitleSpacing: applyChapterTitleSpacing,
    );
    final hit = _cache.get(key);
    if (hit != null) return hit;

    final pages = Paginator(theme: theme, pageSize: pageSize).paginate(
      chapterTitle: chapterTitle,
      content: content,
      images: images,
      applyChapterTitleSpacing: applyChapterTitleSpacing,
    );
    _cache.put(key, pages);
    return pages;
  }

  /// 后台 isolate 分页。参数与返回值都是可发送的纯数据。
  ///
  /// 注意：TextPainter 在 isolate 里可用（dart:ui 文本布局不依赖主 isolate），
  /// 但字体必须在主 isolate 已加载并注册，否则会 fallback 到默认字体，
  /// 导致分页结果与主 isolate 不一致——这是最常见的「同一参数结果不一致」坑。
  Future<List<PageLayout>> paginateInBackground({
    required int bookId,
    required int chapterIndex,
    required String chapterTitle,
    required String content,
    required Size pageSize,
    required BookTheme theme,
    List<InlineImage> images = const <InlineImage>[],
    bool applyChapterTitleSpacing = true,
  }) async {
    final key = LayoutKey.of(
      bookId: bookId,
      chapterIndex: chapterIndex,
      pageSize: pageSize,
      theme: theme,
      applyChapterTitleSpacing: applyChapterTitleSpacing,
    );
    final hit = _cache.get(key);
    if (hit != null) return hit;

    final pages = await compute(_paginateInIsolate, <String, Object?>{
      'title': chapterTitle,
      'content': content,
      'width': pageSize.width,
      'height': pageSize.height,
      'theme': theme,
      'images': images,
      'spacing': applyChapterTitleSpacing,
    });
    _cache.put(key, pages);
    return pages;
  }

  void invalidateBook(int bookId) => _cache.invalidateBook(bookId);
}

/// isolate 入口。必须是顶层函数。
List<PageLayout> _paginateInIsolate(Map<String, Object?> args) {
  final theme = args['theme']! as BookTheme;
  final size = Size(args['width']! as double, args['height']! as double);
  return Paginator(theme: theme, pageSize: size).paginate(
    chapterTitle: args['title']! as String,
    content: args['content']! as String,
    images: (args['images'] as List<InlineImage>?) ?? const <InlineImage>[],
    applyChapterTitleSpacing: args['spacing']! as bool,
  );
}

/// 阅读位置：以字符偏移记录，而不是页码。
///
/// 旋转屏幕 / 改字号后重新分页，用偏移反查页码即可保持位置不丢。
@immutable
class ReadingPosition {
  const ReadingPosition({
    required this.chapterIndex,
    required this.charOffset,
  });

  final int chapterIndex;
  final int charOffset;

  /// 在给定分页结果里反查页码。找不到时返回最近的页（不会越界）。
  static int pageIndexFor(List<PageLayout> pages, int charOffset) {
    if (pages.isEmpty) return 0;
    var lo = 0;
    var hi = pages.length - 1;
    while (lo < hi) {
      final mid = (lo + hi) ~/ 2;
      if (pages[mid].endOffset <= charOffset) {
        lo = mid + 1;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  /// 该页内偏移占页区间的比例（用于恢复到具体行）。
  static double progressWithin(PageLayout page, int charOffset) {
    final span = page.endOffset - page.startOffset;
    if (span <= 0) return 0;
    return ((charOffset - page.startOffset) / span).clamp(0.0, 1.0);
  }

  @override
  bool operator ==(Object other) =>
      other is ReadingPosition &&
      other.chapterIndex == chapterIndex &&
      other.charOffset == charOffset;

  @override
  int get hashCode => Object.hash(chapterIndex, charOffset);

  @override
  String toString() => 'ReadingPosition(ch$chapterIndex @$charOffset)';
}
