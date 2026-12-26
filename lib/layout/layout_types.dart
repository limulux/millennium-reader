import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

/// 内容块的种类。分页器只认块，不关心块从 TXT 还是 EPUB 来。
enum BlockKind { chapterTitle, paragraph, image }

/// EPUB 内嵌图。intrinsic 尺寸来自图片本身，分页时按比例缩放。
@immutable
class InlineImage {
  const InlineImage({
    required this.path,
    required this.intrinsicWidth,
    required this.intrinsicHeight,
    this.bytes,
  });

  /// 相对应用沙盒的路径（导入时落盘后的位置）。
  final String path;
  final double intrinsicWidth;
  final double intrinsicHeight;

  /// 可选：直接持有字节，避免运行期再读盘。
  final Uint8List? bytes;
}

/// 参与分页的最小单位。
@immutable
class LayoutBlock {
  const LayoutBlock({
    required this.kind,
    required this.startOffset,
    this.text = '',
    this.image,
  });

  final BlockKind kind;

  /// 在**章节正文**中的 UTF-16 偏移。阅读位置记录的就是它（不是页码）。
  final int startOffset;

  final String text;
  final InlineImage? image;
}

/// 一行文本的最终位置（页面本地坐标，原点 = 页面左上角）。
@immutable
class LineBox {
  const LineBox({
    required this.text,
    required this.startOffset,
    required this.endOffset,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    required this.blockIndex,
    required this.isFirstLineOfBlock,
    required this.isLastLineOfBlock,
    this.hangingWidth = 0,
    this.isTitle = false,
  });

  final String text;

  /// 章节正文中的 UTF-16 区间 [startOffset, endOffset)。
  final int startOffset;
  final int endOffset;

  final double x;
  final double y;
  final double width;
  final double height;

  final int blockIndex;
  final bool isFirstLineOfBlock;
  final bool isLastLineOfBlock;

  /// 行末悬挂标点超出右边界的宽度（用于绘制时不被裁掉）。
  final double hangingWidth;

  final bool isTitle;

  double get right => x + width;
  double get bottom => y + height;
}

/// 参与分页后的图片位置。
@immutable
class PlacedImage {
  const PlacedImage({
    required this.blockIndex,
    required this.image,
    required this.rect,
  });

  final int blockIndex;
  final InlineImage image;
  final Rect rect;
}

/// 一页的分页结果。
@immutable
class PageLayout {
  const PageLayout({
    required this.pageIndex,
    required this.lines,
    required this.images,
    required this.startOffset,
    required this.endOffset,
    required this.isFirstPage,
    required this.isLastPage,
  });

  final int pageIndex;
  final List<LineBox> lines;
  final List<PlacedImage> images;

  /// 本页覆盖的章节正文 UTF-16 区间。
  final int startOffset;
  final int endOffset;

  final bool isFirstPage;
  final bool isLastPage;

  bool containsOffset(int offset) =>
      offset >= startOffset && offset < endOffset;

  /// 该页在给定选择区间内的行（用于绘制选中高亮）。
  Iterable<LineBox> linesInRange(int start, int end) sync* {
    for (final line in lines) {
      if (line.endOffset <= start) continue;
      if (line.startOffset >= end) continue;
      yield line;
    }
  }
}

/// 正文里代表「此处有一张图」的占位符。
///
/// 导入器把 EPUB 的 <img> 换成独占一行的该字符，并按出现顺序把图片放进
/// [Paginator] 的 images 列表。占位符必须独占一行，否则不参与分页。
const String kImagePlaceholder = '\uFFFC';
