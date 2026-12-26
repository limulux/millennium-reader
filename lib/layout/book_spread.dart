import 'dart:math' as math;
import 'dart:ui';

import '../theme/book_theme.dart';
import 'layout_types.dart';

bool isBookSpread(Size size) =>
    size.width >= 300 && size.height >= 220 && size.width >= size.height * 1.2;

/// 手机横屏：双页且可用高度很矮（典型 890×331、914×380，扣掉状态栏和导航栏
/// 后的安全区）。这种屏幕很宽很矮，如果仍按高度 1.55 倍限制书框宽度，整本书
/// 只占屏幕中间一半，两侧空出大片暗墙，每页正文一行只剩六七个字。
bool isCompactLandscape(Size size) =>
    isBookSpread(size) && size.height < 500;

/// A spread has two portrait leaves. Limit its width on very wide displays.
double bookFrameWidth(Size viewport) {
  if (!isBookSpread(viewport)) return viewport.width;
  // 手机横屏：书框直接铺满可用宽度（2.75 倍高度只是防折叠屏展开 / 超宽屏
  // 时两页拉得过长），让双页摊开占满整块屏幕。
  if (isCompactLandscape(viewport)) {
    return math.min(viewport.width, viewport.height * 2.75);
  }
  return math.min(viewport.width, viewport.height * 1.55);
}

Size bookFrameSize(Size viewport) => isBookSpread(viewport)
    ? Size(bookFrameWidth(viewport),
        math.min(viewport.height, viewport.width / 1.4))
    : viewport;

Size bookPageSize(Size size) =>
    isBookSpread(size) ? Size(size.width / 2, size.height) : size;

/// 阅读页真正用于分页的页边距。书架的「开书前预热分页」也走这里，两边算出的
/// 缓存键（页尺寸 + 页边距）才会一致，开长章节不必再等一次协作分页。
///
/// [frame] 是书框尺寸：竖屏单页就是视口；横屏双页是整本摊开的书框。
PageMargin readerPageMargin(PageMargin margin, Size frame) {
  if (isBookSpread(frame)) {
    if (isCompactLandscape(frame)) {
      // 手机横屏：上下只给紧凑工具栏留位（顶 36 / 底 44），左右收到 32，
      // 正文区从「一行六七字、四五页行」回到能正常阅读的密度。
      return margin.copyWith(
          top: (frame.height * .13).clamp(40.0, 50.0),
          bottom: (frame.height * .16).clamp(50.0, 60.0),
          inner: 32,
          outer: 32);
    }
    return margin.copyWith(
        top: math.max(margin.top, 72.0),
        bottom: math.max(margin.bottom, 70.0),
        inner: 42,
        outer: 42);
  }
  // 宽屏单页限制行长，保留纸面与书脊的连续感。
  final extra = ((frame.width - 760 - margin.inner - margin.outer) / 2)
      .clamp(0.0, double.infinity);
  return margin.copyWith(
      top: math.max(margin.top, 72.0),
      bottom: math.max(margin.bottom, 70.0),
      inner: margin.inner + extra,
      outer: margin.outer + extra);
}

/// Pair consecutive physical pages within each chapter. An odd final page
/// leaves the facing page blank.
List<PageLayout> pairBookPages(List<PageLayout> pages, double pageWidth) {
  final result = <PageLayout>[];
  for (var i = 0; i < pages.length; i += 2) {
    final left = pages[i];
    final right = i + 1 < pages.length ? pages[i + 1] : null;
    final lines = <LineBox>[...left.lines];
    final images = <PlacedImage>[...left.images];
    if (right != null) {
      for (final l in right.lines) {
        lines.add(LineBox(
            text: l.text,
            startOffset: l.startOffset,
            endOffset: l.endOffset,
            x: l.x + pageWidth,
            y: l.y,
            width: l.width,
            height: l.height,
            blockIndex: l.blockIndex,
            isFirstLineOfBlock: l.isFirstLineOfBlock,
            isLastLineOfBlock: l.isLastLineOfBlock,
            hangingWidth: l.hangingWidth,
            isTitle: l.isTitle));
      }
      for (final image in right.images) {
        images.add(PlacedImage(
            blockIndex: image.blockIndex,
            image: image.image,
            rect: image.rect.shift(Offset(pageWidth, 0))));
      }
    }
    result.add(PageLayout(
        pageIndex: result.length,
        lines: lines,
        images: images,
        startOffset: left.startOffset,
        endOffset: (right ?? left).endOffset,
        isFirstPage: left.isFirstPage,
        isLastPage: (right ?? left).isLastPage));
  }
  return result;
}
