import 'dart:math' as math;
import 'dart:ui' show Rect, Size;

import 'package:characters/characters.dart';

import '../theme/book_theme.dart';
import 'layout_types.dart';
import 'line_breaker.dart';

/// 排版分页引擎。
///
/// 输入：章节文本 + 页面尺寸 + [BookTheme]（字体/字号/行高/页边距都在 theme 里）。
/// 输出：[PageLayout] 列表，每页含文本片段与每行位置。
///
/// 确定性保证：同一输入必然产出完全相同的输出——没有随机、没有时间依赖、
/// 没有依赖 HashMap 迭代顺序。验收标准「多次分页结果完全一致」由构造保证。
class Paginator {
  Paginator({
    required this.theme,
    required this.pageSize,
    this.verifyWithTextPainter = true,
  });

  final BookTheme theme;
  final Size pageSize;
  final bool verifyWithTextPainter;

  Rect get contentRect => theme.contentRect(pageSize);

  /// 把章节切成分页结果。
  ///
  /// [applyChapterTitleSpacing] 对应 debug flag「章节起始页留白」。
  /// 关闭时章首标题下方不留额外空白——用来单独验收该项的贡献。
  List<PageLayout> paginate({
    required String chapterTitle,
    required String content,
    List<InlineImage> images = const <InlineImage>[],
    bool applyChapterTitleSpacing = true,
  }) {
    final pages = <PageLayout>[];
    for (final _ in paginateSteps(
        chapterTitle: chapterTitle,
        content: content,
        images: images,
        applyChapterTitleSpacing: applyChapterTitleSpacing,
        result: pages)) {}
    return List<PageLayout>.unmodifiable(pages);
  }

  /// Keeps the same layout state between yields so pages remain identical.
  Iterable<void> paginateSteps({
    required String chapterTitle,
    required String content,
    required List<PageLayout> result,
    List<InlineImage> images = const <InlineImage>[],
    bool applyChapterTitleSpacing = true,
  }) sync* {
    final blocks = buildBlocks(chapterTitle, content, images);
    final bodyMetrics = GlyphMetrics(style: theme.bodyStyle);
    final titleMetrics = GlyphMetrics(style: theme.titleStyle);
    final bodyBreaker = LineBreaker(
      metrics: bodyMetrics,
      hangPunctuation: theme.hangPunctuation,
      verifyWithTextPainter: verifyWithTextPainter,
    );
    final titleBreaker = LineBreaker(
      metrics: titleMetrics,
      hangPunctuation: false,
      verifyWithTextPainter: verifyWithTextPainter,
    );

    final rect = contentRect;
    final contentWidth = rect.width;
    final top = rect.top;
    final bottom = rect.bottom;
    final lineH = theme.lineHeightPx;
    final titleLineH = theme.titleLineHeightPx;
    final titleSpacing =
        applyChapterTitleSpacing ? theme.chapterTitleSpacing : 0.0;

    final pages = result;
    var work = 0;
    var lines = <LineBox>[];
    var placedImages = <PlacedImage>[];
    var y = top;
    var pageStart = -1;
    var pageEnd = -1;

    void note(int start, int end) {
      if (pageStart < 0 || start < pageStart) pageStart = start;
      if (end > pageEnd) pageEnd = end;
    }

    void newPage() {
      if (lines.isEmpty && placedImages.isEmpty) return;
      pages.add(PageLayout(
        pageIndex: pages.length,
        lines: List<LineBox>.unmodifiable(lines),
        images: List<PlacedImage>.unmodifiable(placedImages),
        startOffset: pageStart < 0 ? 0 : pageStart,
        endOffset: pageEnd < 0 ? 0 : pageEnd,
        isFirstPage: pages.isEmpty,
        isLastPage: false,
      ));
      lines = <LineBox>[];
      placedImages = <PlacedImage>[];
      y = top;
      pageStart = -1;
      pageEnd = -1;
    }

    bool pageIsEmpty() => lines.isEmpty && placedImages.isEmpty;

    for (var bi = 0; bi < blocks.length; bi++) {
      final block = blocks[bi];

      switch (block.kind) {
        // —— 章首标题：居中，下方留白更大 ——
        case BlockKind.chapterTitle:
          final drafts = titleBreaker.breakParagraph(
            block.text,
            maxWidth: contentWidth,
          );
          final needed = drafts.length * titleLineH + titleSpacing;
          if (y + needed > bottom && !pageIsEmpty()) newPage();
          for (final d in drafts) {
            final x = rect.left + (contentWidth - d.width) / 2;
            lines.add(LineBox(
              text: d.text,
              startOffset: block.startOffset + d.start,
              endOffset: block.startOffset + d.end,
              x: x,
              y: y,
              width: d.width,
              height: titleLineH,
              blockIndex: bi,
              isFirstLineOfBlock: d.isFirst,
              isLastLineOfBlock: d.isLast,
              hangingWidth: d.hangingWidth,
              isTitle: true,
            ));
            note(block.startOffset + d.start, block.startOffset + d.end);
            y += titleLineH;
          }
          y += titleSpacing;

        // —— 段落：断行 + 孤行控制 ——
        case BlockKind.paragraph:
          final drafts = <LineDraft>[];
          for (final _ in bodyBreaker.breakParagraphSteps(block.text,
              maxWidth: contentWidth,
              firstLineIndent: theme.paragraphIndent,
              result: drafts)) {
            yield null;
          }
          final n = drafts.length;
          var done = 0;
          var guard = 0;
          while (done < n && guard++ < 100000) {
            final left = n - done;
            final room = bottom - y;
            var can = room >= lineH ? (room / lineH).floor() : 0;
            if (can > left) can = left;

            if (can <= 0) {
              if (pageIsEmpty()) {
                can = 1; // 页面再矮也至少放一行，保证推进
              } else {
                newPage();
                continue;
              }
            }

            // 孤行控制：
            //   段首孤行 —— 段落第一行独占页底 → 整段推到下一页
            //   段尾孤行 —— 段落最后一行独占页首 → 少放一行，让两行一起过去
            if (left >= 2) {
              if (can == 1 && !pageIsEmpty()) {
                newPage();
                continue;
              }
              if (can == left - 1 && left >= 3) {
                can = left - 2;
              }
            }

            for (var k = 0; k < can; k++) {
              final d = drafts[done + k];
              lines.add(LineBox(
                text: d.text,
                startOffset: block.startOffset + d.start,
                endOffset: block.startOffset + d.end,
                x: rect.left + d.indent,
                y: y,
                width: d.width,
                height: lineH,
                blockIndex: bi,
                isFirstLineOfBlock: d.isFirst,
                isLastLineOfBlock: d.isLast,
                hangingWidth: d.hangingWidth,
              ));
              note(block.startOffset + d.start, block.startOffset + d.end);
              y += lineH;
            }
            done += can;
            if (guard % 8 == 0) yield null;
            if (done < n) {
              newPage();
            } else {
              y += theme.paragraphSpacing;
            }
          }

        // —— 图片：按比例缩放并参与分页 ——
        case BlockKind.image:
          final img = block.image!;
          final maxH = bottom - top;
          var w = img.intrinsicWidth;
          var h = img.intrinsicHeight;
          if (w <= 0 || h <= 0) break;
          final scale = math.min(1.0, math.min(contentWidth / w, maxH / h));
          w *= scale;
          h *= scale;
          if (y + h > bottom && !pageIsEmpty()) newPage();
          placedImages.add(PlacedImage(
            blockIndex: bi,
            image: img,
            rect: Rect.fromLTWH(rect.left + (contentWidth - w) / 2, y, w, h),
          ));
          note(block.startOffset, block.startOffset + kImagePlaceholder.length);
          y += h + theme.paragraphSpacing;
      }
      work += block.text.length + 1;
      if (work >= 2048) {
        work = 0;
        yield null;
      }
    }

    bodyMetrics.dispose();
    titleMetrics.dispose();

    newPage();

    if (pages.isEmpty) {
      // 空章节也要有一页，避免阅读器出现「无页」状态
      pages.addAll(<PageLayout>[
        const PageLayout(
          pageIndex: 0,
          lines: <LineBox>[],
          images: <PlacedImage>[],
          startOffset: 0,
          endOffset: 0,
          isFirstPage: true,
          isLastPage: true,
        ),
      ]);
      return;
    }

    // 回填 isLastPage（PageLayout 不可变，重建最后一页）
    final last = pages.removeLast();
    pages.add(PageLayout(
      pageIndex: last.pageIndex,
      lines: last.lines,
      images: last.images,
      startOffset: last.startOffset,
      endOffset: last.endOffset,
      isFirstPage: last.isFirstPage,
      isLastPage: true,
    ));
  }

  /// 文本 → 块序列。导出为 static 以便单测与导入器复用。
  static List<LayoutBlock> buildBlocks(
    String chapterTitle,
    String content,
    List<InlineImage> images,
  ) {
    final blocks = <LayoutBlock>[];
    // 彩页和地图保持整页展示，避免标题单独占一页。
    final imageOnly = content.trim().isNotEmpty &&
        content.replaceAll(kImagePlaceholder, '').trim().isEmpty;
    if (chapterTitle.trim().isNotEmpty && !imageOnly) {
      blocks.add(LayoutBlock(
        kind: BlockKind.chapterTitle,
        startOffset: 0,
        text: chapterTitle.trim(),
      ));
    }

    var imageIndex = 0;
    var offset = 0;
    final rawLines = content.split('\n');
    for (final raw in rawLines) {
      final lineStart = offset;
      offset += raw.length + 1; // +1 = '\n'

      // 去掉首尾空白，同时修正偏移，保证偏移始终指向原文
      var lead = 0;
      while (lead < raw.length && _isBlank(raw.codeUnitAt(lead))) {
        lead++;
      }
      var tail = raw.length;
      while (tail > lead && _isBlank(raw.codeUnitAt(tail - 1))) {
        tail--;
      }
      if (tail <= lead) continue;

      final text = raw.substring(lead, tail);
      final startOffset = lineStart + lead;

      if (_isImageLine(text)) {
        for (final _ in text.characters) {
          if (imageIndex >= images.length) break;
          blocks.add(LayoutBlock(
            kind: BlockKind.image,
            startOffset: startOffset,
            image: images[imageIndex++],
          ));
        }
        continue;
      }

      blocks.add(LayoutBlock(
        kind: BlockKind.paragraph,
        startOffset: startOffset,
        text: text,
      ));
    }
    return blocks;
  }

  static bool _isBlank(int c) => c == 0x20 || c == 0x09 || c == 0x0D;

  static bool _isImageLine(String text) {
    if (text.isEmpty) return false;
    for (final ch in text.characters) {
      if (ch != kImagePlaceholder) return false;
    }
    return true;
  }
}
