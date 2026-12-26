part of 'spine_painter.dart';

/// 全局灯光：固定在书架视口上的暖光池（灯在书柜左上方）。
///
/// 由书架在每排木柜之上、书脊之下分段调用：灯固定在视口上，滚动时不动，
/// 书柜从灯下经过，越往下越暗；书脊文字画在光之上，颜色不会被光染得
/// 深浅不一。
class ShelfLampPainter extends CustomPainter {
  const ShelfLampPainter({
    required this.shelfTheme,
    this.viewportTop = 0,
    this.viewportHeight,
    this.insetLeft = 0,
    this.insetRight = 0,
    this.insetTop = 0,
    this.insetBottom = 0,
    this.scrollController,
    this.contentTop = 0,
  }) : super(repaint: scrollController);

  final ShelfTheme shelfTheme;

  /// 这一段（这一排）在书架视口里的顶部 y。绘制时把它平移回视口坐标，
  /// 让整片光池始终锚定在视口左上角，而不是跟着每排走。
  final double viewportTop;

  /// 书架视口高度；为空时退回自身高度 + [viewportTop]。
  final double? viewportHeight;

  /// 内腔裁剪（以这一排的局部坐标计，逻辑像素）：把柔光挡在木框之外。
  ///
  /// 立梃 / 顶冠 / 层板 / 柜脚不参与柔光，轮廓交给 WoodShelfPainter 的
  /// 窄倒角与暗线；背板上的光池仍锚定视口（滚动时不动）。
  final double insetLeft;
  final double insetRight;
  final double insetTop;
  final double insetBottom;

  /// 书架滚动控制器。给出时直接由它计算 [viewportTop]（由 painter 自己
  /// 监听滚动触发重画，调用方无需在滚动时重建 widget）；为空时退回
  /// 构造时传入的静态 [viewportTop]（测试与静态绘制用）。
  final ScrollController? scrollController;

  /// 这一排在滚动内容里的顶部 y。仅在 [scrollController] 非空时使用。
  final double contentTop;

  double get _currentViewportTop {
    final controller = scrollController;
    if (controller == null) return viewportTop;
    return contentTop - (controller.hasClients ? controller.offset : 0.0);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final viewportTop = _currentViewportTop;
    final h = viewportHeight ?? (size.height + viewportTop);
    if (w <= 0 || h <= 0) return;
    // 内腔裁剪在「这一排的局部坐标」里做（先裁、再平移回视口坐标）。
    // 于是不论这一排滚到视口的哪个位置（viewportTop 可正可负），
    // 柔光都只落在背板内腔：立梃 / 顶冠 / 层板 / 柜脚一个像素都不罩。
    final interior = Rect.fromLTRB(
      insetLeft,
      insetTop,
      w - insetRight,
      size.height - insetBottom,
    );
    if (interior.width <= 0 || interior.height <= 0) return;
    canvas.save();
    canvas.clipRect(interior);
    canvas.translate(0, -viewportTop);
    final rect = Rect.fromLTWH(0, 0, w, h);
    final lamp = shelfTheme.lamp;

    // 主光池：左上往右下衰减
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(w * .16, h * .04),
          w * 1.25,
          <Color>[
            lamp.withValues(alpha: .34),
            lamp.withValues(alpha: .13),
            lamp.withValues(alpha: 0),
          ],
          const <double>[0, .42, 1],
        ),
    );
    // 顶部灯罩漏下的一层暖白洗光
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h * .55),
          <Color>[
            lamp.withValues(alpha: .12),
            lamp.withValues(alpha: 0),
          ],
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant ShelfLampPainter old) =>
      old.shelfTheme != shelfTheme ||
      old.viewportTop != viewportTop ||
      old.scrollController != scrollController ||
      old.contentTop != contentTop ||
      old.viewportHeight != viewportHeight ||
      old.insetLeft != insetLeft ||
      old.insetRight != insetRight ||
      old.insetTop != insetTop ||
      old.insetBottom != insetBottom;
}

/// 书柜底部收口：最后一块层板之下继续画柜体背板、两侧立梃与柜脚线。
class ShelfBasePainter extends CustomPainter {
  const ShelfBasePainter({required this.shelfTheme, required this.plinth});

  final ShelfTheme shelfTheme;

  /// 柜脚线高度（逻辑像素）。
  final double plinth;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final t = shelfTheme;
    final rect = Offset.zero & size;

    // 柜内背板继续向下：已经离开灯区，沉进暗部
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          <Color>[
            Color.lerp(t.woodDark, t.woodBase, .16)!,
            const Color(0xFF0A0605),
          ],
        ),
    );
    // 两侧立梃继续到底
    WoodShelfPainter.paintStiles(canvas, size, t);

    // 柜脚线：上沿窄暖亮倒角 + 1px 暗线，正面往下沉暗；下沿地面接触影。
    // 柔光已裁在柜脚之外，这里不再有宽光带，轮廓靠窄倒角读清楚。
    final ph = math.min(plinth, h);
    final top = h - ph;
    final board = Rect.fromLTWH(0, top, w, ph);
    canvas.drawRect(
      board,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, top),
          Offset(0, h),
          <Color>[
            Color.lerp(t.woodBase, t.woodLight, .38)!,
            Color.lerp(t.woodBase, t.woodDark, .28)!,
            Color.lerp(t.woodDark, const Color(0xFF000000), .42)!,
          ],
          const <double>[0, .38, 1],
        ),
    );
    // 左受光、右渐暗（收在柜脚面内）
    canvas.drawRect(
      board,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, top),
          Offset(w, top),
          <Color>[
            t.lamp.withValues(alpha: .13),
            const Color(0x00FFFFFF),
            const Color(0x40000000),
          ],
          const <double>[0, .5, 1],
        ),
    );
    // 上沿 1.2px 暖亮倒角
    const bevel = 1.2;
    canvas.drawRect(
      Rect.fromLTWH(0, top, w, bevel),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          <Color>[
            Color.lerp(t.woodLight, t.lamp, .56)!.withValues(alpha: .92),
            Color.lerp(t.woodLight, t.lamp, .36)!.withValues(alpha: .74),
            Color.lerp(t.woodLight, t.lamp, .16)!.withValues(alpha: .46),
          ],
          const <double>[0, .5, 1],
        ),
    );
    // 倒角下紧贴 1px 暗线
    canvas.drawRect(
      Rect.fromLTWH(0, top + bevel, w, 1.0),
      Paint()..color = const Color(0x8C0B0604),
    );
    // 最底边一道地面接触影
    canvas.drawRect(
      Rect.fromLTWH(0, h - 2, w, 2),
      Paint()..color = const Color(0xAA000000),
    );
  }

  @override
  bool shouldRepaint(covariant ShelfBasePainter old) =>
      old.shelfTheme != shelfTheme || old.plinth != plinth;
}

/// 书柜外的墙面：近黑的暖棕墙 + 左上打来的暖光 + 暗角。
///
/// 铺在书架页整屏最底层；书柜（各排木背板）盖在它上面。
class LibraryBackdropPainter extends CustomPainter {
  LibraryBackdropPainter({required this.shelfTheme, this.light = 1.0});

  final ShelfTheme shelfTheme;

  /// 台灯亮度 0→1：0 时整屏正好是 [ShelfTheme.woodWall]（与原生启动页、
  /// Scaffold 同色，冷启动不闪白），1 时是完整的夜书房光效。
  final double light;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final rect = Offset.zero & size;
    final l = light.clamp(0.0, 1.0);
    if (l <= 0) {
      canvas.drawRect(rect, Paint()..color = shelfTheme.woodWall);
      return;
    }

    // 墙面：底部先铺一层 woodWall，再把原渐变按 l 叠上去——l=0 时
    // 只剩纯 woodWall，l=1 时与原实现逐像素一致。
    canvas.drawRect(rect, Paint()..color = shelfTheme.woodWall);
    Color fade(Color c) => c.withValues(alpha: c.a * l);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          <Color>[
            fade(Color.lerp(shelfTheme.woodWall, shelfTheme.woodBase, .26)!),
            fade(shelfTheme.woodWall),
            fade(const Color(0xFF080504)),
          ],
          const <double>[0, .44, 1],
        ),
    );

    // 台灯暖光：从左上斜照进来
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(w * .16, h * .10),
          w * 1.05,
          <Color>[
            shelfTheme.lamp.withValues(alpha: .30 * l),
            shelfTheme.lamp.withValues(alpha: .10 * l),
            shelfTheme.lamp.withValues(alpha: 0),
          ],
          const <double>[0, .42, 1],
        ),
    );

    // 暗角：四角沉下去，把视线收进灯下的书柜
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset(w * .34, h * .30),
          math.max(w, h) * .82,
          <Color>[
            const Color(0x00000000),
            fade(const Color(0x1F000000)),
            fade(const Color(0xB0050302)),
          ],
          const <double>[0, .48, 1],
        ),
    );

    // 墙面肌理：几块不均匀的暖/暗斑 + 细颗粒，让空墙不像纯色渐变；
    // 这是「壁纸/灰泥」的旧墙，不是塑料背景板。
    const rng = SeededRng(0x0A11);
    for (var i = 0; i < 5; i++) {
      final c = Offset(
        w * (.12 + rng.unit(i * 3) * .78),
        h * (.10 + rng.unit(i * 3 + 1) * .80),
      );
      final r = math.max(w, h) * (.18 + rng.unit(i * 3 + 2) * .26);
      canvas.drawCircle(
        c,
        r,
        Paint()
          ..shader = ui.Gradient.radial(
            c,
            r,
            <Color>[
              (i.isEven ? shelfTheme.lamp : const Color(0xFF000000))
                  .withValues(alpha: (i.isEven ? .035 : .05) * l),
              const Color(0x00000000),
            ],
          ),
      );
    }
    for (var i = 0; i < 90; i++) {
      final x = rng.unit(400 + i * 3) * w;
      final y = rng.unit(401 + i * 3) * h;
      final r = .5 + rng.unit(402 + i * 3) * 1.3;
      canvas.drawCircle(
        Offset(x, y),
        r,
        Paint()
          ..color = (i.isEven ? shelfTheme.lamp : const Color(0xFF000000))
              .withValues(alpha: (i.isEven ? .03 : .045) * l),
      );
    }
  }

  @override
  bool shouldRepaint(covariant LibraryBackdropPainter old) =>
      old.shelfTheme != shelfTheme || old.light != light;
}

/// 布面织纹叠加：盖在任意底色上（封面、书脊通用）。
///
/// 织纹本身规则，可以直接平铺；颜色仍由底下的底色决定。
class ClothOverlayPainter extends CustomPainter {
  ClothOverlayPainter({
    required this.scale,
    required this.strength,
  }) : super(repaint: TextureStore.revision);

  final double scale;
  final double strength;

  @override
  void paint(Canvas canvas, Size size) {
    final cloth = TextureStore.cloth;
    if (cloth == null || strength <= 0) return;

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = ui.ImageShader(
          cloth,
          TileMode.repeated,
          TileMode.repeated,
          Matrix4.diagonal3Values(scale, scale, 1).storage,
        )
        ..colorFilter = TextureStore.neutralFilter(
          TextureStore.clothMean,
          strength: strength,
        )
        ..blendMode = BlendMode.multiply,
    );
  }

  @override
  bool shouldRepaint(covariant ClothOverlayPainter old) =>
      old.scale != scale || old.strength != strength;
}
