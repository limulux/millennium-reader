import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';

import 'package:paper_book_reader/layout/layout_cache.dart';
import 'package:paper_book_reader/layout/layout_types.dart';
import 'package:paper_book_reader/layout/paginator.dart';
import 'package:paper_book_reader/theme/book_theme.dart';

String _buildChapter(int paragraphs) {
  final buffer = StringBuffer();
  for (var i = 0; i < paragraphs; i++) {
    buffer.writeln(
      '第$i段：这是一段用于分页测试的中文正文，包含标点，比如逗号，句号。'
      '它还夹着 English words 和数字 ${i}1234，用来验证混排时的断行与避头尾。'
      '（括号）也不应该出现在行首或行末的禁则位置。',
    );
    buffer.writeln();
  }
  return buffer.toString();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const theme = BookTheme.standard;
  const size = Size(390, 844);
  final content = _buildChapter(60);

  Paginator paginatorFor(Size s, {BookTheme t = theme}) =>
      Paginator(theme: t, pageSize: s);

  group('分页引擎', () {
    test('同一参数多次分页结果完全一致', () {
      final a = paginatorFor(size).paginate(
        chapterTitle: '第一章 起点',
        content: content,
      );
      final b = paginatorFor(size).paginate(
        chapterTitle: '第一章 起点',
        content: content,
      );

      expect(a.length, b.length);
      for (var i = 0; i < a.length; i++) {
        expect(a[i].lines.length, b[i].lines.length);
        for (var k = 0; k < a[i].lines.length; k++) {
          expect(a[i].lines[k].text, b[i].lines[k].text);
          expect(a[i].lines[k].startOffset, b[i].lines[k].startOffset);
          expect(a[i].lines[k].x, b[i].lines[k].x);
          expect(a[i].lines[k].y, b[i].lines[k].y);
          expect(a[i].lines[k].width, b[i].lines[k].width);
        }
      }
    });

    test('页与页的字符区间不重叠且单调递增', () {
      final pages = paginatorFor(size).paginate(
        chapterTitle: '第一章',
        content: content,
      );
      expect(pages.length, greaterThan(1));
      for (var i = 1; i < pages.length; i++) {
        expect(
            pages[i].startOffset, greaterThanOrEqualTo(pages[i - 1].endOffset));
      }
      expect(pages.first.isFirstPage, isTrue);
      expect(pages.last.isLastPage, isTrue);
      expect(pages.where((p) => p.isLastPage).length, 1);
    });

    test('所有行都在正文区内（悬挂标点允许略微出界）', () {
      final pages = paginatorFor(size).paginate(
        chapterTitle: '第一章',
        content: content,
      );
      final rect = theme.contentRect(size);
      for (final page in pages) {
        for (final line in page.lines) {
          expect(line.y, greaterThanOrEqualTo(rect.top - 0.01));
          expect(line.bottom, lessThanOrEqualTo(rect.bottom + 0.01));
          expect(line.x, greaterThanOrEqualTo(rect.left - 0.01));
          expect(line.right - line.hangingWidth,
              lessThanOrEqualTo(rect.right + 0.5));
        }
      }
    });

    test('孤行控制：非单行页上，同一段落不会只占一行', () {
      final pages = paginatorFor(size).paginate(
        chapterTitle: '第一章',
        content: content,
      );
      for (final page in pages) {
        if (page.lines.length <= 1) continue; // 退化页不约束
        final perBlock = <int, int>{};
        for (final line in page.lines) {
          if (line.isTitle) continue; // 章首标题本来就只有一行
          perBlock[line.blockIndex] = (perBlock[line.blockIndex] ?? 0) + 1;
        }
        for (final entry in perBlock.entries) {
          expect(entry.value, greaterThanOrEqualTo(2),
              reason: '第 ${page.pageIndex} 页上段落 ${entry.key} 只占一行');
        }
      }
    });

    test('章首标题下方留白开关生效', () {
      final withSpacing = paginatorFor(size).paginate(
        chapterTitle: '第一章 起点',
        content: content,
        applyChapterTitleSpacing: true,
      );
      final without = paginatorFor(size).paginate(
        chapterTitle: '第一章 起点',
        content: content,
        applyChapterTitleSpacing: false,
      );

      double firstBodyLineY(List<PageLayout> pages) =>
          pages.first.lines.firstWhere((l) => !l.isTitle).y;

      expect(firstBodyLineY(withSpacing),
          greaterThan(firstBodyLineY(without) + 10));
    });

    test('图片按比例缩放并参与分页', () {
      final pages = paginatorFor(size).paginate(
        chapterTitle: '含图章节',
        content: '正文第一段。\n$kImagePlaceholder\n正文第二段。',
        images: const <InlineImage>[
          InlineImage(
              path: '/tmp/a.png', intrinsicWidth: 1200, intrinsicHeight: 600),
        ],
      );
      final images = pages.expand((p) => p.images).toList();
      expect(images.length, 1);
      final rect = images.first.rect;
      final contentRect = theme.contentRect(size);
      expect(rect.width, lessThanOrEqualTo(contentRect.width + 0.01));
      // 宽高比保持 2:1
      expect(rect.width / rect.height, closeTo(2.0, 0.01));
      expect(rect.top, greaterThanOrEqualTo(contentRect.top - 0.01));
    });

    test('空章节也会产出一页', () {
      final pages = paginatorFor(size).paginate(
        chapterTitle: '',
        content: '',
      );
      expect(pages.length, 1);
      expect(pages.first.lines, isEmpty);
    });

    test('旋转屏幕后重新分页，字符偏移能定位到正确页', () {
      final portrait = paginatorFor(const Size(390, 844)).paginate(
        chapterTitle: '第一章',
        content: content,
      );
      const targetPage = 3;
      final offset = portrait[targetPage].startOffset;

      final landscape = paginatorFor(const Size(844, 390)).paginate(
        chapterTitle: '第一章',
        content: content,
      );
      expect(landscape.length, isNot(equals(portrait.length)),
          reason: '尺寸变了，页数应当变化');

      final restored = ReadingPosition.pageIndexFor(landscape, offset);
      expect(landscape[restored].containsOffset(offset), isTrue,
          reason: '旋转后位置丢失');
    });

    test('分页缓存：同 key 命中，不同尺寸不命中', () {
      final cache = LayoutCache();
      final key = LayoutKey.of(
        bookId: 1,
        chapterIndex: 0,
        pageSize: size,
        theme: theme,
        applyChapterTitleSpacing: true,
      );
      final other = LayoutKey.of(
        bookId: 1,
        chapterIndex: 0,
        pageSize: const Size(844, 390),
        theme: theme,
        applyChapterTitleSpacing: true,
      );

      expect(cache.get(key), isNull);
      final pages = paginatorFor(size).paginate(
        chapterTitle: '第一章',
        content: content,
      );
      cache.put(key, pages);
      expect(cache.get(key), same(pages));
      expect(cache.get(other), isNull);
    });

    test('1 万字章节分页耗时 < 200ms', () {
      final big = _buildChapter(110); // 约 1.1 万字
      final paginator = paginatorFor(size);
      // 预热字形缓存（真实场景下同一本书第二次分页会命中缓存）
      paginator.paginate(chapterTitle: '预热', content: big);

      final sw = Stopwatch()..start();
      final pages = paginator.paginate(chapterTitle: '第一章', content: big);
      sw.stop();

      expect(pages, isNotEmpty);
      expect(sw.elapsedMilliseconds, lessThan(200),
          reason: '分页耗时 ${sw.elapsedMilliseconds}ms 超预算');
    });
  });
}
