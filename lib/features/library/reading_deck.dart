import 'dart:math' as math;

import 'package:flutter/gestures.dart'
    show GestureBinding, PointerScrollEvent, PointerSignalEvent;
import 'package:material_ui/material_ui.dart';

import '../../library/reader_library.dart';
import '../../models/book_data.dart';
import '../../shelf/cover_design.dart';
import '../../theme/book_theme.dart';

/// 顶部「继续阅读」堆叠卡组。
///
/// 每本书一张卡，记录各自进度；上下滑动像翻一叠卡片一样切换。
/// 只占一张卡的高度 + 两层露边，不额外占用书架空间。
class ReadingDeck extends StatefulWidget {
  /// 竖屏卡片组总高（112 卡高 + 上下各 6dp 露边），供首页加载时占位用。
  static const double portraitDeckHeight = 124;

  const ReadingDeck({
    super.key,
    required this.items,
    required this.progressOf,
    required this.onOpen,
    required this.coverKey,
    this.openingBookId,
    this.coverWarmup,
    this.compact = false,
  });

  /// 卡组顺序（通常按最近阅读排）。
  final List<LibraryBook> items;
  final double Function(LibraryBook entry) progressOf;
  final void Function(LibraryBook entry) onOpen;

  /// 最前面那张卡的封面 key（开书动画的起跳点）。
  final GlobalKey coverKey;

  /// 正在飞出的书：封面临时让位给开书动画。
  final int? openingBookId;

  /// 藏在最前一张卡封面底下的一次性预热层（着色器预热用，用户看不见）。
  final Widget? coverWarmup;

  /// 横屏紧凑模式：卡高 112 → 60、封面 50×70 → 32×46，保留
  /// 「继续阅读/最近加入」、书名、章节、进度，省掉底部提示行。
  /// 上下滑动切换多本的交互与动画完全保留（拖拽距离按卡高折算）。
  /// 默认 false，竖屏与既有测试保持原样。
  final bool compact;

  @override
  State<ReadingDeck> createState() => _ReadingDeckState();
}

class _ReadingDeckState extends State<ReadingDeck>
    with SingleTickerProviderStateMixin {
  /// 单张卡高度。
  static const double _cardH = 112;

  /// 后面两层各露出的边。
  static const double _peek = 6;

  /// 卡组总高（含两层露边）。
  static const double deckHeight = _cardH + _peek * 2;

  /// 紧凑模式：单张卡高与露边。总高 60 + 3×2 = 66dp（横屏 411dp 高时
  /// 给书架留出至少一整排 216dp 的空间）。
  static const double _compactCardH = 60;
  static const double _compactPeek = 3;

  double get _cardHeight => widget.compact ? _compactCardH : _cardH;
  double get _peekSize => widget.compact ? _compactPeek : _peek;
  double get _deckHeight =>
      widget.compact ? _compactCardH + _compactPeek * 2 : deckHeight;

  late final AnimationController _anim = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Animation<double>? _settle;
  bool _commit = false;
  int _dir = 1;

  /// 带方向的拖动进度：正值=向上（下一本），负值=向下（上一本）。
  double _signed = 0;
  int _index = 0;

  @override
  void didUpdateWidget(covariant ReadingDeck oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 旋转屏幕 / 进入或退出紧凑模式：打断进行中的滑动，避免半张卡的
    // 偏移量按旧卡高折算后卡在新布局里。
    if (oldWidget.compact != widget.compact) {
      _anim.stop();
      _anim.removeListener(_onTick);
      _signed = 0;
      _settle = null;
    }
    final items = widget.items;
    if (items.isEmpty) {
      _index = 0;
      return;
    }
    // 条目数量或身份变化时尽量停留在同一本书上
    final oldItems = oldWidget.items;
    if (oldItems.isNotEmpty && oldItems.length != items.length) {
      final oldId = oldItems[_index.clamp(0, oldItems.length - 1)].book.id;
      final found = items.indexWhere((e) => e.book.id == oldId);
      _index = found < 0 ? 0 : found;
    } else if (oldItems.isNotEmpty &&
        _index < oldItems.length &&
        oldItems[_index].book.id != items[_index.clamp(0, items.length - 1)].book.id) {
      final oldId = oldItems[_index].book.id;
      final found = items.indexWhere((e) => e.book.id == oldId);
      _index = found < 0 ? 0 : found;
    }
    if (_index >= items.length) _index = 0;
  }

  @override
  void dispose() {
    _anim.removeListener(_onTick);
    _anim.dispose();
    super.dispose();
  }

  void _onTick() {
    setState(() => _signed = _settle?.value ?? 0);
  }

  void _animateTo(double target, {required bool commit}) {
    _commit = commit;
    _settle = Tween<double>(begin: _signed, end: target).animate(
      CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic),
    );
    _anim.removeListener(_onTick);
    _anim.addListener(_onTick);
    _anim.forward(from: 0).whenCompleteOrCancel(() {
      if (!mounted) return;
      setState(() {
        if (_commit) {
          final n = widget.items.length;
          if (n > 0) _index = ((_index + _dir) % n + n) % n;
        }
        _signed = 0;
        _settle = null;
      });
      _anim.removeListener(_onTick);
    });
  }

  void _onDragStart(DragStartDetails details) {
    if (_anim.isAnimating) return;
    _anim.removeListener(_onTick);
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (_anim.isAnimating) return;
    final dy = details.primaryDelta ?? 0;
    // 1 张卡的高度对应「翻过去一张」
    // 手指往上（dy<0）→ 下一张
    var next = _signed - dy / (_cardHeight * 0.86);
    if (widget.items.length <= 1) {
      // 只有一本书：原地橡皮筋，不切换
      next *= 0.22;
    }
    setState(() => _signed = next.clamp(-1.05, 1.05));
  }

  void _onDragEnd(DragEndDetails details) {
    if (_anim.isAnimating) return;
    final v = details.velocity.pixelsPerSecond.dy;
    final n = widget.items.length;
    if (n <= 1) {
      _animateTo(0, commit: false);
      return;
    }
    final bool goNext;
    if (_signed >= 0.26 || v < -420) {
      goNext = true;
    } else if (_signed <= -0.26 || v > 420) {
      goNext = false;
    } else {
      _animateTo(0, commit: false);
      return;
    }
    _dir = goNext ? 1 : -1;
    _animateTo(goNext ? 1.0 : -1.0, commit: true);
  }

  /// 桌面鼠标滚轮切书：向下滚 = 下一本，向上滚 = 上一本。
  ///
  /// 用 pointerSignalResolver 抢在书架 Scrollable 之前处理，这样在卡片上
  /// 滚轮只切书、不会同时把书架也滚走；只有一本或正在动画时不抢，滚轮
  /// 正常滚动书架。
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (_anim.isAnimating) return;
    if (widget.items.length <= 1) return;
    final dy = event.scrollDelta.dy;
    if (dy.abs() < 2) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!mounted || _anim.isAnimating) return;
      if (widget.items.length <= 1) return;
      _dir = dy > 0 ? 1 : -1;
      _animateTo(_dir > 0 ? 1.0 : -1.0, commit: true);
    });
  }

  void _onDragCancel() {
    // 单纯点按也会让带方向的拖动手势进入 cancel：没拖动过就什么都不做，
    // 否则一次点按会把 240ms 的归零动画跑起来，紧接着的滑动会被当成动画中。
    if (_anim.isAnimating || _signed.abs() < 0.001) return;
    _animateTo(0, commit: false);
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();
    final n = items.length;
    final index = _index.clamp(0, n - 1);
    final current = items[index];
    final nextIndex = (index + 1) % n;
    final prevIndex = (index - 1 + n) % n;
    final next = items[nextIndex];
    final prev = items[prevIndex];
    final p = _signed;
    final up = p >= 0;
    final q = p.abs();

    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;

    final bool showNext = n > 1 && (up || p.abs() < 0.001);
    final bool showPrev = n > 1 && p < 0;

    final children = <Widget>[];

    // —— 底层：更后面的几张只露边 ——
    if (n > 2 && up) {
      children.add(_backShell(theme, depth: 2, visible: 1.0));
    } else if (n > 2) {
      children.add(_backShell(theme, depth: 2, visible: 0.9));
    }

    if (showNext) {
      // 下一张：从堆叠里升到最前
      final s = 0.955 + 0.045 * q;
      children.add(Positioned(
        top: (1 - q) * _peekSize,
        left: 0,
        right: 0,
        height: _cardHeight,
        child: IgnorePointer(
          child: Transform.scale(
            scale: s,
            child: Stack(fit: StackFit.expand, children: [
              _card(
                theme,
                next,
                position: nextIndex,
                count: n,
                dim: (1 - q) * 0.12,
                key: null,
              ),
            ]),
          ),
        ),
      ));
    }

    if (showPrev) {
      // 上一张在下面垫着（缩小），当前卡滑下去，上一张从顶部盖上来
      if (n > 2) children.add(_backShell(theme, depth: 2, visible: 1.0));
      children.add(Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: _cardHeight,
        child: IgnorePointer(
          child: Transform.scale(
            scale: 0.955 + 0.045 * (1 - q),
            child: _card(theme, next, position: nextIndex, count: n,
                dim: 0.06, key: null),
          ),
        ),
      ));
      // 当前卡变暗缩小
      children.add(Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: _cardHeight,
        child: IgnorePointer(
          child: Transform.scale(
            scale: 1 - 0.045 * q,
            child: _card(theme, current, position: index, count: n,
                dim: 0.16 * q, key: null),
          ),
        ),
      ));
      // 上一张从上方滑入
      children.add(Positioned(
        top: -(1 - q) * (_cardHeight + 22),
        left: 0,
        right: 0,
        height: _cardHeight,
        child: IgnorePointer(
          child: Opacity(
            opacity: math.min(1.0, 0.35 + q),
            child: _card(theme, prev, position: prevIndex, count: n,
                dim: 0.04 * (1 - q), key: null),
          ),
        ),
      ));
    }

    if (up && p.abs() < 0.001) {
      // 静止：只画当前卡在最上层
      children.add(Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: _cardHeight,
        child: _frontCard(theme, current, index, n),
      ));
    } else if (up) {
      // 当前卡被向上推走
      children.add(Positioned(
        top: 0,
        left: 0,
        right: 0,
        height: _cardHeight,
        child: IgnorePointer(
          ignoring: q > 0.02,
          child: Transform.translate(
            offset: Offset(0, -q * (_cardHeight + 28)),
            child: Transform.rotate(
              angle: -0.024 * q,
              child: Opacity(
                opacity: (1 - q * 0.92).clamp(0.0, 1.0),
                child: Transform.scale(
                  scale: 1 - 0.03 * q,
                  child: _card(
                    theme,
                    current,
                    position: index,
                    count: n,
                    dim: 0.10 * q,
                    key: widget.coverKey,
                    coverHidden: widget.openingBookId == current.book.id,
                  ),
                ),
              ),
            ),
          ),
        ),
      ));
    }

    return Semantics(
      label: '继续阅读卡片，上下滑动切换，第 ${index + 1} 本，共 $n 本',
      child: ClipRect(
        child: SizedBox(
          height: _deckHeight,
          child: Listener(
            onPointerSignal: _onPointerSignal,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _anim.isAnimating
                  ? null
                  : () {
                      if (p.abs() < 0.02) widget.onOpen(current);
                    },
              onVerticalDragStart: _onDragStart,
              onVerticalDragUpdate: _onDragUpdate,
              onVerticalDragEnd: _onDragEnd,
              onVerticalDragCancel: _onDragCancel,
              child: Stack(clipBehavior: Clip.none, children: children),
            ),
          ),
        ),
      ),
    );
  }

  /// 后面第 [depth] 层的露边：只有纸壳，没有内容。
  Widget _backShell(BookTheme theme, {required int depth, required double visible}) {
    final paper = Color.lerp(theme.sheet, const Color(0xFFF3E4C8), .30)!;
    final tone = Color.lerp(paper, const Color(0xFF5A3D22), 0.055 * depth)!;
    return Positioned(
      top: depth * _peekSize,
      left: 10.0 * depth,
      right: 10.0 * depth,
      height: _cardHeight,
      child: IgnorePointer(
        child: Opacity(
          opacity: visible,
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: tone,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: theme.accent.withValues(alpha: .13),
              ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: const Color(0xFF0A0604).withValues(alpha: .22),
                  blurRadius: 8,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _frontCard(
      BookTheme theme, LibraryBook entry, int position, int count) {
    return _card(
      theme,
      entry,
      position: position,
      count: count,
      dim: 0,
      key: widget.coverKey,
      coverHidden: widget.openingBookId == entry.book.id,
      withWarmup: true,
    );
  }

  Widget _card(
    BookTheme theme,
    LibraryBook entry, {
    required int position,
    required int count,
    required double dim,
    Key? key,
    bool coverHidden = false,
    bool withWarmup = false,
  }) {
    final paper = Color.lerp(theme.sheet, const Color(0xFFF3E4C8), .30)!;
    final book = entry.book;
    final progress = widget.progressOf(entry);
    final hasProgress = book.hasReadingProgress;
    final chapterLabel =
        hasProgress ? '第 ${book.lastReadChapter + 1} 章' : '${entry.chapters.length} 章';
    final status = hasProgress
        ? '已读 ${(progress * 100).round().clamp(1, 100)}%'
        : '${entry.chapters.length} 章 · 未读';

    final compact = widget.compact;
    Widget coverSlot = Container(
      key: key,
      width: compact ? 32 : 50,
      height: compact ? 46 : 70,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        boxShadow: <BoxShadow>[
          BoxShadow(
              color: const Color(0xFF000000).withValues(alpha: .28),
              blurRadius: 5,
              offset: const Offset(0, 2)),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: Stack(fit: StackFit.expand, children: [
          if (withWarmup && widget.coverWarmup != null)
            IgnorePointer(
              child: ExcludeSemantics(child: widget.coverWarmup!),
            ),
          if (book.coverBytes != null)
            Image.memory(book.coverBytes!,
                fit: BoxFit.cover, cacheWidth: 150, gaplessPlayback: true)
          else
            _MiniCover(book: book),
        ]),
      ),
    );
    if (coverHidden && key != null) {
      coverSlot = Opacity(opacity: 0, child: coverSlot);
    }

    final card = Container(
      height: _cardHeight,
      decoration: BoxDecoration(
        color: paper,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: theme.accent.withValues(alpha: .18)),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: const Color(0xFF0A0604).withValues(alpha: .40),
            blurRadius: 14,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      padding: compact
          ? const EdgeInsets.fromLTRB(10, 4, 10, 4)
          : const EdgeInsets.fromLTRB(12, 11, 12, 10),
      child: Row(
        crossAxisAlignment:
            compact ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          coverSlot,
          SizedBox(width: compact ? 9 : 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(children: [
                  Text(hasProgress ? '继续阅读' : '最近加入',
                      style: TextStyle(
                          color: theme.accent,
                          fontSize: compact ? 9.5 : 10.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: compact ? .8 : 1.1,
                          height: compact ? 1.15 : null)),
                  SizedBox(width: compact ? 6 : 8),
                  if (count > 1)
                    Text('${position + 1}/$count',
                        style: TextStyle(
                            color: theme.inkFaint.withValues(alpha: .85),
                            fontSize: compact ? 9 : 10,
                            letterSpacing: .4,
                            height: compact ? 1.15 : null)),
                  const Spacer(),
                  Text(chapterLabel,
                      style: TextStyle(
                          color: theme.inkFaint,
                          fontSize: compact ? 9.5 : 10,
                          letterSpacing: .3,
                          height: compact ? 1.15 : null)),
                ]),
                SizedBox(height: compact ? 1 : 3),
                Text(book.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: theme.ink,
                        fontSize: compact ? 14 : 16,
                        fontWeight: FontWeight.w600,
                        height: compact ? 1.2 : 1.25)),
                SizedBox(height: compact ? 1 : 2),
                Text(
                    book.author.trim().isEmpty
                        ? status
                        : '${book.author} · $status',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: theme.inkFaint,
                        fontSize: compact ? 10 : 11,
                        height: compact ? 1.25 : 1.35)),
                SizedBox(height: compact ? 3 : 7),
                ClipRRect(
                  borderRadius: BorderRadius.circular(2),
                  child: SizedBox(
                    height: compact ? 2.4 : 3,
                    child: Stack(children: [
                      Positioned.fill(
                        child: ColoredBox(
                            color: theme.ink.withValues(alpha: .10)),
                      ),
                      FractionallySizedBox(
                        widthFactor: progress.clamp(0.0, 1.0),
                        child: ColoredBox(color: theme.accent),
                      ),
                    ]),
                  ),
                ),
                // 紧凑（横屏）模式把高度让给书架：底部这句提示与进度/章节
                // 信息重复，隐藏它；其余信息（继续阅读/最近加入、书名、
                // 章节、已读百分比、进度条）全部保留。
                if (!compact) ...[
                  const SizedBox(height: 6),
                  Row(children: [
                    Expanded(
                      child: Text(
                          hasProgress ? '接着上次读到的地方' : '还没读过，从第一页开始',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              TextStyle(color: theme.inkFaint, fontSize: 10)),
                    ),
                    Icon(Icons.arrow_forward_rounded,
                        size: 14, color: theme.accent),
                  ]),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    final dimmed = dim <= 0.001
        ? card
        : Stack(fit: StackFit.expand, children: [
            card,
            IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: const Color(0xFF1A100A).withValues(alpha: dim),
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
            ),
          ]);

    return dimmed;
  }
}

/// 小封面兜底：与书架/3D 封面同一款统一封面，50×70 走紧凑版式
/// （去徽饰与印文、缩字号），不依赖图片资源。
class _MiniCover extends StatelessWidget {
  const _MiniCover({required this.book});
  final BookData book;

  @override
  Widget build(BuildContext context) {
    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;
    return CustomPaint(
      painter: DefaultCoverPainter(
        title: book.title,
        author: book.author,
        seed: book.id,
        fontFamily: theme.fontFamily,
      ),
    );
  }
}
