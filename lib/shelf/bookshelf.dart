import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';

import '../models/book_data.dart';
import '../randomness/seeded_rng.dart';
import '../theme/book_theme.dart';
import '../theme/shelf_theme.dart';
import 'cover_bake.dart';
import 'cover_image.dart';
import 'spine_painter.dart';
import 'spine_title.dart';

part 'book_spine_tile.dart';
part 'book_cover_parts.dart';

/// 启动入场节奏：木柜层板先逐排「长」出来，书脊再逐本从层板上立起。
///
/// 两个动画都由调用方的总时间线裁出 0→1；[Bookshelf] 只负责按行号 / 书序号
/// 错峰，用裁切 + 位移呈现——不改布局尺寸，不新增图片、模糊或 shader。
/// 入场完成后包装层直接返回子树，不留在树上增加常驻开销。
@immutable
class ShelfIntroMotion {
  const ShelfIntroMotion({
    required this.grow,
    required this.books,
    this.rowStagger = .10,
    this.rowSpan = .60,
    this.bookStagger = .065,
    this.bookSpan = .48,
  });

  /// 0→1：整面木柜（含空层板、柜脚）逐排长出。
  final Animation<double> grow;

  /// 0→1：书脊逐本从层板上立起。
  final Animation<double> books;

  /// 相邻两排错开的进度（占 grow 的 0→1 比例）。
  final double rowStagger;

  /// 单排从开始到完全显现占 grow 的比例。
  final double rowSpan;

  /// 相邻两本书错开的进度（占 books 的 0→1 比例）。
  final double bookStagger;

  /// 单本从开始到完全立稳占 books 的比例。
  final double bookSpan;

  double rowProgress(int index) {
    final start = math.min(index * rowStagger, math.max(0.0, 1 - rowSpan));
    return ((grow.value - start) / rowSpan).clamp(0.0, 1.0);
  }

  double bookProgress(int index) {
    final start = math.min(index * bookStagger, math.max(0.0, 1 - bookSpan));
    return ((books.value - start) / bookSpan).clamp(0.0, 1.0);
  }
}

/// 书架：书以书脊形式横向排列在木质层板上。
///
/// 性能：每本书一个 RepaintBoundary（书架行内显式包了一层；ListView 默认
/// 只包整排），每排木柜、整屏墙面各自在独立图层；随滚动每帧重画的只有
/// 柔光层。书脊是纯 CustomPainter 绘制，无图片解码、无模糊滤镜。
class Bookshelf extends StatefulWidget {
  const Bookshelf({
    super.key,
    required this.books,
    required this.onOpenBook,
    this.onOpenFromShelf,
    this.onGrab,
    this.onPutBack,
    this.shelfTheme = ShelfTheme.standard,
    this.coverBuilder,
    this.spineKeys,
    this.intro,
    this.skeleton = false,
  });

  final List<BookData> books;
  final void Function(BookData book) onOpenBook;
  final void Function(BookData book, Rect coverRect)? onOpenFromShelf;
  final VoidCallback? onGrab;

  /// 抽出的书还没打开就被再点一下推回书架时回调（放归架音效）。
  final VoidCallback? onPutBack;
  final ShelfTheme shelfTheme;

  /// 每本书的定位 key（可选）：合书返回时用它找到书脊位置，把书插回原位。
  final Map<int, GlobalKey<BookSpineTileState>>? spineKeys;

  /// 封面兜底：web 没有文件系统，或封面尚未生成时使用。
  final Widget Function(BookData book, double width, double height)?
      coverBuilder;

  /// 启动入场节奏；为空时书架按原样静态呈现（默认，测试与老路径不受影响）。
  final ShelfIntroMotion? intro;

  /// 加载骨架：不摆书，只把木柜层板按视口铺满（与真实书架同一套木柜，
  /// 数据到达后在同一位置直接长书脊，布局不跳）。必须配合 [intro] 使用，
  /// 单独使用时表现为一个不可滚动的空书架。
  final bool skeleton;

  @override
  State<Bookshelf> createState() => _BookshelfState();
}

class _BookshelfState extends State<Bookshelf> {
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final books = widget.skeleton ? const <BookData>[] : widget.books;
    final shelfTheme = widget.shelfTheme;
    final bookTheme = Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;
    return LayoutBuilder(builder: (context, constraints) {
      final k = math.min(constraints.maxWidth / 400, constraints.maxHeight * 0.52 / shelfTheme.bookHeight).clamp(0.85, 2.6);
      final theme = shelfTheme.scaled(k);
      final rowHeight = theme.bookHeight + 40 * k + theme.boardThickness;
      // 行尾留一个书挡的位置，再算每排能放几本。
      final available = math.max(1.0, constraints.maxWidth - 48 * k - 12 * k);
      final widths = <double>[
        for (final book in books) shelfSpineWidth(theme, book) + 6 * k,
      ];
      var rows = <List<int>>[];
      var row = <int>[];
      var used = 0.0;
      for (var i = 0; i < books.length; i++) {
        final width = widths[i];
        if (row.isNotEmpty && used + width > available) {
          rows.add(row);
          row = <int>[];
          used = 0;
        }
        row.add(i);
        used += width;
      }
      if (row.isNotEmpty) rows.add(row);
      // 均衡每排本数：11 本排成 6+5，而不是 10+1 留下孤零零的一本。
      if (rows.length > 1) {
        final rowCount = rows.length;
        final base = books.length ~/ rowCount;
        final extra = books.length % rowCount;
        final balanced = <List<int>>[];
        var cursor = 0;
        for (var r = 0; r < rowCount; r++) {
          final take = base + (r < extra ? 1 : 0);
          balanced.add([for (var i = cursor; i < cursor + take; i++) i]);
          cursor += take;
        }
        rows = balanced;
      }
      final plinth = (28 * k).clamp(18.0, 44.0);
      // —— 末排之后收口：补空层板 + 柜脚，别让下面露出黑墙；书架永远可以
      // 继续向下滑（书再多也不会让最后一排贴着屏幕底/FAB）——
      final viewport = constraints.maxHeight.isFinite ? constraints.maxHeight : 0.0;
      var filler = viewport > 0 ? viewport - rows.length * rowHeight : 0.0;
      var emptyRows = 0;
      if (widget.skeleton && viewport > 0) {
        // 加载骨架：把空层板铺满整个书架视口，下方接柜脚；书到位后
        // 真实书架（第一排摆书 + 余下空层板）与它共用同一套木柜和行高。
        emptyRows = math.max(1, ((viewport - plinth) / rowHeight).floor());
        filler = viewport - emptyRows * rowHeight;
        if (filler < plinth && emptyRows > 1) {
          emptyRows -= 1;
          filler += rowHeight;
        }
      } else if (rows.isNotEmpty) {
        while (filler >= rowHeight * 0.86 && emptyRows < 3) {
          emptyRows++;
          filler -= rowHeight;
        }
        if (emptyRows == 0) {
          // 需要滚动的书架：末尾固定再接一排空层板，给「书放不下」和
          // 「最后一排被 FAB 挡住」留出继续下滑的空间。
          emptyRows = 1;
          filler -= rowHeight;
        }
      }
      // 不够一屏时用 filler 撑满；能滚动时只保留自然柜脚高度。
      final footerHeight = math.max(filler, plinth);
      final showBase = widget.skeleton || rows.isNotEmpty || filler > 0.5;
      final itemCount = rows.length + emptyRows + (showBase ? 1 : 0);
      final lampViewport = viewport > 0 ? viewport : null;
      final intro = widget.intro;

      Widget wrapRow(Widget child, int rowIndex) {
        if (intro == null) return child;
        return _ShelfRowGrowth(
          motion: intro,
          rowIndex: rowIndex,
          drop: 12 * k,
          child: child,
        );
      }

      Widget wrapBook(Widget child, int bookIndex) {
        if (intro == null) return child;
        // 立起位移取一整个书高：起点完全裁在层板下，终点正好落回槽位。
        return _ShelfBookRise(
          motion: intro,
          index: bookIndex,
          rise: theme.bookHeight,
          child: child,
        );
      }

      return ListView.builder(
        controller: _scroll,
        // 书架永远可下滑（短书架也能轻拉一下，长书架一直滑到空层板 + 柜脚）。
        // 加载骨架不可滑：只等数据到位，不让用户把空层板拉走。
        physics: widget.skeleton
            ? const NeverScrollableScrollPhysics()
            : const AlwaysScrollableScrollPhysics(),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          if (index < rows.length) {
            final rowIndices = rows[index];
            final rowBooks = [for (final i in rowIndices) books[i]];
            return wrapRow(SizedBox(key: ValueKey("shelf-row-$index"), height: rowHeight,
              child: Stack(children: [
                Positioned.fill(child: RepaintBoundary(child: CustomPaint(
                  painter: WoodShelfPainter(
                    shelfTheme: theme,
                    theme: bookTheme,
                    rowIndex: index,
                    rowHeight: rowHeight,
                  )))),
                // 灯光在木柜之上、书脊之下：只给木柜打光，书脊文字保持
                // 同一颜色（以前光叠在书上，书脊字会随位置忽暖忽淡）。
                Positioned.fill(
                  child: IgnorePointer(
                    child: _RowLamp(
                      controller: _scroll,
                      shelfTheme: shelfTheme,
                      contentTop: index * rowHeight,
                      viewportHeight: lampViewport,
                      // 柔光只落在背板内腔：顶冠 / 立梃 / 层板 / 柜脚不参与。
                      insetTop: index == 0 ? kShelfCrownHeight : 0,
                      insetBottom: theme.boardThickness,
                    ),
                  ),
                ),
                Positioned(left: 24 * k, right: 24 * k, bottom: theme.boardThickness,
                  height: theme.bookHeight + 40 * k,
                  child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    // 每本书脊单独一层 RepaintBoundary：整排共享 ListView 的
                    // item 边界，柔光（随滚动每帧重画）或某一本书的抽出动画
                    // 都会让边界内所有书脊跟着重新走一遍 SpinePainter.paint
                    // （布纹 shader + 几十层渐变 + 字形）。单独成层后，滚动时
                    // 只重画柔光，抽书时只重画被抽的那一本。
                    for (var j = 0; j < rowBooks.length; j++) Padding(padding: EdgeInsets.symmetric(horizontal: 3 * k),
                      child: wrapBook(
                        RepaintBoundary(
                          child: BookSpineTile(
                            key: widget.spineKeys?[rowBooks[j].id] ?? ValueKey(rowBooks[j].id),
                            book: rowBooks[j], shelfTheme: theme,
                            onOpen: widget.onOpenBook,
                            onOpenFromShelf: widget.onOpenFromShelf,
                            onGrab: widget.onGrab,
                            onPutBack: widget.onPutBack,
                            coverBuilder: widget.coverBuilder)),
                        rowIndices[j],
                      )),
                    // 书挡：黄铜书立，顶住这一排的最后一本书
                    _Bookend(k: k, shelfTheme: theme, height: theme.bookHeight * 0.58),
                  ])),
              ])), index);
          }
          final emptyIndex = index - rows.length;
          if (emptyIndex < emptyRows) {
            // 空层板：和上面同一种木柜，只是没摆书
            return wrapRow(SizedBox(
              key: ValueKey("shelf-empty-$emptyIndex"),
              height: rowHeight,
              child: Stack(children: [
                Positioned.fill(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: WoodShelfPainter(
                        shelfTheme: theme,
                        theme: bookTheme,
                        rowIndex: rows.length + emptyIndex,
                        rowHeight: rowHeight,
                      ),
                    ),
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: _RowLamp(
                      controller: _scroll,
                      shelfTheme: shelfTheme,
                      contentTop: index * rowHeight,
                      viewportHeight: lampViewport,
                      insetTop: index == 0 ? kShelfCrownHeight : 0,
                      insetBottom: theme.boardThickness,
                    ),
                  ),
                ),
              ]),
            ), index);
          }
          return wrapRow(SizedBox(
            key: const ValueKey("shelf-footer"),
            height: footerHeight,
            child: Stack(children: [
              Positioned.fill(
                child: RepaintBoundary(
                  child: CustomPaint(
                    painter: ShelfBasePainter(shelfTheme: theme, plinth: plinth),
                  ),
                ),
              ),
              Positioned.fill(
                child: IgnorePointer(
                  child: _RowLamp(
                    controller: _scroll,
                    shelfTheme: shelfTheme,
                    contentTop: index * rowHeight,
                    viewportHeight: lampViewport,
                    // 柜脚线也不罩柔光；背板上方的影仍由灯池自然过渡。
                    insetBottom: plinth,
                  ),
                ),
              ),
            ]),
          ), index);
        },
      );
    });
  }
}

/// 一整排木柜「长出来」：底边对齐裁切（先露层板与书脚，再往上长满）+
/// 轻微向上落位。包装本身不改变布局尺寸；进度到 1 后直接返回 child。
class _ShelfRowGrowth extends StatelessWidget {
  const _ShelfRowGrowth({
    required this.motion,
    required this.rowIndex,
    required this.drop,
    required this.child,
  });

  final ShelfIntroMotion motion;
  final int rowIndex;
  final double drop;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: motion.grow,
        child: child,
        builder: (context, child) {
          final raw = motion.rowProgress(rowIndex);
          if (raw >= 1) return child!;
          final t = Curves.easeOutCubic.transform(raw);
          // 整排内容（木柜 + 灯池 + 书脊 + 书挡）先缓存成一层：逐帧只改
          // 裁切 / 位移并复用这一层的纹理，不重画灯池与书挡的渐变。
          return ClipRect(
            clipper: _BottomUpRevealClipper(t),
            child: Transform.translate(
              offset: Offset(0, drop * (1 - t)),
              child: RepaintBoundary(child: child),
            ),
          );
        },
      );
}

/// 单本书从层板后立起来：按自身槽位裁切，整本从下往上滑入。
class _ShelfBookRise extends StatelessWidget {
  const _ShelfBookRise({
    required this.motion,
    required this.index,
    required this.rise,
    required this.child,
  });

  final ShelfIntroMotion motion;
  final int index;
  final double rise;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: motion.books,
        child: child,
        builder: (context, child) {
          final raw = motion.bookProgress(index);
          if (raw >= 1) return child!;
          final t = Curves.easeOutCubic.transform(raw);
          return ClipRect(
            child: Transform.translate(
              offset: Offset(0, rise * (1 - t)),
              child: child,
            ),
          );
        },
      );
}

/// 底边对齐、向上增长的裁切：t=0 全空，t=1 整块可见。
class _BottomUpRevealClipper extends CustomClipper<Rect> {
  const _BottomUpRevealClipper(this.progress);

  final double progress;

  @override
  Rect getClip(Size size) => Rect.fromLTWH(
        0,
        size.height * (1 - progress),
        size.width,
        size.height * progress,
      );

  @override
  bool shouldReclip(covariant _BottomUpRevealClipper old) =>
      old.progress != progress;
}

/// 把全局暖光池画到某一排（或空层板 / 柜脚）的木柜上。
///
/// 灯固定在书架视口上：按当前滚动位置把视口坐标的光池换算到这一排的局部
/// 坐标，只画落在本排范围内的那一段。书脊在它之上绘制，所以光只照木柜，
/// 不会把书脊文字染成随位置变化的颜色。
class _RowLamp extends StatelessWidget {
  const _RowLamp({
    required this.controller,
    required this.shelfTheme,
    required this.contentTop,
    required this.viewportHeight,
    this.insetTop = 0,
    this.insetBottom = 0,
  });

  final ScrollController controller;
  final ShelfTheme shelfTheme;

  /// 这一排在滚动内容里的顶部 y。
  final double contentTop;

  /// 书架视口高度；为空时退回这一排自身高度。
  final double? viewportHeight;

  /// 这一排内腔的上下裁切（局部坐标）：顶冠 / 层板 / 柜脚不参与柔光。
  final double insetTop;
  final double insetBottom;

  @override
  Widget build(BuildContext context) =>
      // 柔光仍随滚动每帧重画，但由 painter 直接监听 ScrollController 触发
      // （`CustomPainter(repaint: ...)`），不再用 AnimatedBuilder 每帧重建
      // 这一排的 ClipRect / CustomPaint widget —— 滚动时只走绘制，不走 build。
      ClipRect(
        child: CustomPaint(
          painter: ShelfLampPainter(
            shelfTheme: shelfTheme,
            contentTop: contentTop,
            scrollController: controller,
            viewportHeight: viewportHeight,
            insetLeft: kShelfStileWidth,
            insetRight: kShelfStileWidth,
            insetTop: insetTop,
            insetBottom: insetBottom,
          ),
        ),
      );
}

