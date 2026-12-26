part of 'spine_painter.dart';

/// 木质书柜：背板 + 暖灯光池 + 侧立梃 + 顶冠 + 层板（受光上沿 / 木纹正面 / 下沿压暗）。
///
/// 灯光锚定在整个书柜的左上角（第一排上方），每排都画同一盏灯，
/// 所以越往下的层板越暗 —— 像书柜旁真的有一盏灯/壁炉。
class WoodShelfPainter extends CustomPainter {
  WoodShelfPainter({
    required this.shelfTheme,
    required this.theme,
    this.rowIndex = 0,
    this.rowHeight = 260,
  }) : super(repaint: TextureStore.revision);

  final ShelfTheme shelfTheme;
  final BookTheme theme;
  final int rowIndex;
  final double rowHeight;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final rect = Offset.zero & size;
    final t = shelfTheme;
    final lamp = t.lamp;
    final wood = TextureStore.wood;
    final grain = t.woodGrainStrength;
    final boardThk = t.boardThickness;
    final boardTop = h - boardThk;

    // 0) 背板底色（暖胡桃，越往下越沉）
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          <Color>[
            Color.lerp(t.woodDark, t.woodBase, .34)!,
            Color.lerp(t.woodDark, const Color(0xFF0B0705), .30)!,
          ],
        ),
    );

    // 1) 木纹：亚光，只留质感，不抢书
    if (wood != null && grain > 0) {
      canvas.drawImageRect(
        wood,
        Rect.fromLTWH(0, 0, wood.width.toDouble(), wood.height.toDouble()),
        rect,
        Paint()
          ..colorFilter = TextureStore.neutralFilter(
            TextureStore.woodMean,
            strength: grain,
          )
          ..blendMode = BlendMode.multiply
          ..filterQuality = FilterQuality.medium,
      );
    } else {
      final rng = SeededRng(0x300D + rowIndex);
      for (var i = 0; i < 70; i++) {
        final x = rng.unit(i * 3) * w;
        final a = rng.unit(i * 3 + 1) * 0.08;
        canvas.drawLine(
          Offset(x, 0),
          Offset(x + rng.signed(i * 3 + 2) * 6, h),
          Paint()
            ..color = t.woodLight.withValues(alpha: a)
            ..strokeWidth = 1 + rng.unit(i * 3 + 3) * 2,
        );
      }
    }

    // 1b) 手绘木纹：在贴图之上再叠一层很淡的顺势纹理 + 木节 + 竖拼缝 + 木纤维，
    //     每一排的纹路都不完全一样，不再是同一张贴图平铺出来的塑料感。
    final grainRng = SeededRng(0x6D2B + rowIndex * 37);
    for (var i = 0; i < 14; i++) {
      final x = (i + .5 + grainRng.signed(i * 5 + 1) * .35) / 14 * w;
      final sway = 5 + grainRng.unit(i * 5 + 2) * 14;
      final dark = grainRng.unit(i * 5 + 3) > .42;
      final alpha = (dark ? .085 : .06) *
          (.55 + grainRng.unit(i * 5 + 4) * .8);
      final path = Path()
        ..moveTo(x - w * .025, 0)
        ..cubicTo(x + sway, h * .3, x - sway, h * .68, x + w * .02, h);
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .7 + grainRng.unit(i * 5 + 5) * 1.2
          ..color = (dark ? const Color(0xFF120B06) : t.woodLight)
              .withValues(alpha: alpha),
      );
    }
    // 木节：很淡的同心年轮（不要一眼看出是画上去的）。
    for (var k = 0; k < 2; k++) {
      final kx = w * (.2 + .6 * grainRng.unit(300 + k * 9));
      final ky = h * (.26 + .42 * grainRng.unit(301 + k * 9));
      final kr = 4.0 + grainRng.unit(302 + k * 9) * 7;
      for (var ring = 1; ring <= 3; ring++) {
        canvas.drawOval(
          Rect.fromCenter(
              center: Offset(kx, ky),
              width: kr * ring * 1.15,
              height: kr * ring * 1.9),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8
            ..color = const Color(0xFF120B06).withValues(alpha: .07),
        );
      }
    }
    // 背板竖拼缝：暗缝 + 一道暖亮边，打破整片贴图的重复感。
    for (final frac in const <double>[.34, .71]) {
      final x = w * frac;
      canvas.drawRect(
        Rect.fromLTWH(x - .8, 0, 1.6, h),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(x - .8, 0),
            Offset(x + .8, 0),
            const <Color>[
              Color(0x00000000),
              Color(0x2E120B06),
              Color(0x00000000),
            ],
            const <double>[0, .5, 1],
          ),
      );
      canvas.drawLine(
        Offset(x + 1.6, 0),
        Offset(x + 1.6, h),
        Paint()
          ..strokeWidth = .8
          ..color = t.woodLight.withValues(alpha: .05),
      );
    }
    // 木纤维细丝：短促的浅/深小丝，增加「木头」细节而不是满屏噪声。
    for (var i = 0; i < 70; i++) {
      final x = grainRng.unit(600 + i * 3) * w;
      final y = grainRng.unit(601 + i * 3) * h;
      final len = 3 + grainRng.unit(602 + i * 3) * 13;
      final light = i.isEven;
      canvas.drawLine(
        Offset(x, y),
        Offset(x + grainRng.signed(603 + i * 3) * 1.4, y + len),
        Paint()
          ..strokeWidth = .7
          ..color = (light ? t.woodLight : const Color(0xFF120B06))
              .withValues(alpha: light ? .05 : .06),
      );
    }

    // 3) 自上而下的光衰减：背板下半沉入暗部。
    //     暗部压低，让木纹在下半段仍然可辨，而不是糊成一块。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, h * .45),
          Offset(0, h),
          const <Color>[
            Color(0x00000000),
            Color(0x1F000000),
            Color(0x5E0B0604),
          ],
          const <double>[0, .62, 1],
        ),
    );

    // 4) 书脚处的接触影：书挡住灯，背板贴层板的一条暗带
    final foot = math.min(h * 0.30, 74.0);
    canvas.drawRect(
      Rect.fromLTWH(0, boardTop - foot, w, foot),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, boardTop - foot),
          Offset(0, boardTop),
          const <Color>[
            Color(0x00000000),
            Color(0x400B0604),
            Color(0x780B0604),
          ],
          const <double>[0, .7, 1],
        ),
    );

    // 5) 柜体两侧立梃：把整块木头读成「柜子」
    WoodShelfPainter.paintStiles(canvas, size, shelfTheme);

    // 6) 第一排画顶冠；其余排在顶部承接上一层层板投下的阴影
    if (rowIndex == 0) {
      _paintCrown(canvas, size);
    } else {
      final castH = math.min(h * .12, 16.0);
      canvas.drawRect(
        Rect.fromLTWH(0, 0, w, castH),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(0, castH),
            const <Color>[
              Color(0xB3000000),
              Color(0x40000000),
              Color(0x00000000),
            ],
            const <double>[0, .45, 1],
          ),
      );
    }

    // 7) 层板
    final board = Rect.fromLTWH(0, boardTop, w, boardThk);
    canvas.drawRect(board, Paint()..color = t.woodBase);
    if (wood != null && grain > 0) {
      // 层板木纹：取贴图中央一条横带横向拉伸，读作沿板长方向的木纹。
      canvas.drawImageRect(
        wood,
        Rect.fromLTWH(
          0,
          wood.height * 0.42,
          wood.width.toDouble(),
          wood.height * 0.12,
        ),
        board,
        Paint()
          ..colorFilter = TextureStore.neutralFilter(
            TextureStore.woodMean,
            strength: grain * 0.9,
          )
          ..blendMode = BlendMode.multiply
          ..filterQuality = FilterQuality.medium,
      );
    }
    // 层板长向木纹：沿板长方向拉几道很淡的深浅丝，让板面不再是一块平色。
    final boardRng = SeededRng(0x9B31 + rowIndex);
    for (var i = 0; i < 9; i++) {
      final y = boardTop + 1.5 + boardRng.unit(i * 4 + 1) * (boardThk - 3);
      final a = .05 + boardRng.unit(i * 4 + 2) * .06;
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        Paint()
          ..strokeWidth = .7
          ..color = (i.isEven ? t.woodLight : const Color(0xFF120B06))
              .withValues(alpha: a),
      );
    }
    // 层板前沿：柔光不再罩到板上（ShelfLampPainter 按内腔裁剪），改由干净的
    // 窄倒角读轮廓 —— 上沿 1.4px 暖亮 → 紧贴 1px 暗线「切」清楚 → 板面
    // 自上而下沉暗 → 下沿暗线。左段受光、右段渐暗，但都收在板面里。
    final bevel = (boardThk * .10).clamp(1.1, 1.7);
    canvas.drawRect(
      board,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, boardTop),
          Offset(0, h),
          <Color>[
            Color.lerp(t.woodLight, lamp, .30)!.withValues(alpha: .62),
            t.woodBase.withValues(alpha: .28),
            const Color(0xCC120A06),
          ],
          const <double>[0, .42, 1],
        ),
    );
    canvas.drawRect(
      board,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, boardTop),
          Offset(w, boardTop),
          <Color>[
            lamp.withValues(alpha: .15),
            const Color(0x00FFFFFF),
            const Color(0x52000000),
          ],
          const <double>[0, .52, 1],
        ),
    );
    // 上沿暖亮倒角（窄，不再是一道宽光带）
    canvas.drawRect(
      Rect.fromLTWH(0, boardTop, w, bevel),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          <Color>[
            Color.lerp(t.woodLight, lamp, .62)!.withValues(alpha: .96),
            Color.lerp(t.woodLight, lamp, .45)!.withValues(alpha: .84),
            Color.lerp(t.woodLight, lamp, .18)!.withValues(alpha: .54),
          ],
          const <double>[0, .5, 1],
        ),
    );
    // 倒角下紧贴的 1px 暗线：把亮边切出清晰的倒角，而不是糊成一片。
    canvas.drawRect(
      Rect.fromLTWH(0, boardTop + bevel, w, 1.0),
      Paint()..color = const Color(0x8C0B0604),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, boardTop + bevel + 1.0, w, 1.2),
      Paint()..color = const Color(0x330B0604),
    );
    // 层板下沿：暗线收边。
    canvas.drawRect(
      Rect.fromLTWH(0, h - 2.4, w, 1.2),
      Paint()..color = const Color(0xA60B0604),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, h - 1.2, w, 1.2),
      Paint()..color = const Color(0xCC070403),
    );
  }

  /// 柜体两侧立梃（含投影）：独立成静态方法，书架底座也复用它。
  ///
  /// 柔光只落背板内腔（[ShelfLampPainter] 已按 [kShelfStileWidth] 裁掉立梃），
  /// 所以立梃靠清晰的倒角读轮廓：左梃受光 → 外缘 1.2px 暖亮窄线 + 内缘 1px
  /// 暗收边；右梃背光 → 整体压暗、仅内缘一道很窄的边光；两侧投影收紧变实。
  static void paintStiles(Canvas canvas, Size size, ShelfTheme shelfTheme) {
    final w = size.width, h = size.height;
    final t = shelfTheme;
    final lamp = t.lamp;
    const fw = kShelfStileWidth;
    final lit = Color.lerp(t.woodLight, lamp, .42)!;
    final litHi = Color.lerp(t.woodLight, lamp, .68)!;
    final darkest = Color.lerp(t.woodDark, const Color(0xFF070403), .35)!;

    // 左立梃（受光）：外缘暗 → 窄亮倒角 → 木面 → 内缘暗收边
    canvas.drawRect(
      Rect.fromLTWH(0, 0, fw, h),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(fw, 0),
          <Color>[
            darkest,
            Color.lerp(t.woodBase, t.woodLight, .55)!,
            t.woodBase,
            Color.lerp(t.woodBase, t.woodDark, .35)!,
          ],
          const <double>[0, .22, .68, 1],
        ),
    );
    // 外缘 1.2px 暖亮窄倒角（受光面；上亮下略沉，仍读作一整根木头）
    canvas.drawRect(
      Rect.fromLTWH(0, 0, 1.2, h),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          <Color>[
            litHi.withValues(alpha: .88),
            Color.lerp(t.woodLight, lamp, .48)!.withValues(alpha: .56),
          ],
        ),
    );
    // 极窄的高光内侧压一线，避免亮线在木纹上显得像浮着的白条。
    canvas.drawRect(
      Rect.fromLTWH(1.2, 0, .8, h),
      Paint()..color = const Color(0x2E0B0604),
    );
    // 立梃内缘 1px 暗线（与背板交界处干净收口）
    canvas.drawRect(
      Rect.fromLTWH(fw - 1.0, 0, 1.0, h),
      Paint()..color = const Color(0xB30B0604),
    );
    // 立梃投在背板上的影：11px 内收紧（近实远虚，不再拖成一团）
    canvas.drawRect(
      Rect.fromLTWH(fw, 0, 11, h),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(fw, 0),
          const Offset(fw + 11, 0),
          const <Color>[
            Color(0x990B0604),
            Color(0x400B0604),
            Color(0x000B0604),
          ],
          const <double>[0, .45, 1],
        ),
    );

    // 右立梃（背光）：整体压暗；内缘留一道很窄的边光，外缘是清晰的暗边。
    canvas.drawRect(
      Rect.fromLTWH(w - fw, 0, fw, h),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(w - fw, 0),
          Offset(w, 0),
          <Color>[
            Color.lerp(t.woodBase, t.woodLight, .22)!,
            Color.lerp(t.woodBase, t.woodDark, .35)!,
            t.woodDark,
            darkest,
          ],
          const <double>[0, .38, .76, 1],
        ),
    );
    canvas.drawRect(
      Rect.fromLTWH(w - fw, 0, 1.0, h),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          <Color>[
            lit.withValues(alpha: .40),
            lit.withValues(alpha: .18),
          ],
        ),
    );
    canvas.drawRect(
      Rect.fromLTWH(w - fw + 1.0, 0, .8, h),
      Paint()..color = const Color(0x330B0604),
    );
    canvas.drawRect(
      Rect.fromLTWH(w - 1.4, 0, 1.4, h),
      Paint()..color = const Color(0xD9070403),
    );
    // 右梃投在背板上的影：12px 内收紧
    canvas.drawRect(
      Rect.fromLTWH(w - fw - 12, 0, 12, h),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(w - fw - 12, 0),
          Offset(w - fw, 0),
          const <Color>[
            Color(0x000B0604),
            Color(0x660B0604),
            Color(0x990B0604),
          ],
          const <double>[0, .55, 1],
        ),
    );
  }

  /// 顶冠（第一排上方）：面内上亮下暗；顶沿 1.4px 暖亮倒角 + 紧贴 1px 暗线，
  /// 下沿暗收边与 8px 的实影。柔光不再罩在冠板上，轮廓由这些窄线读出来。
  void _paintCrown(Canvas canvas, Size size) {
    final w = size.width;
    final t = shelfTheme;
    final lamp = t.lamp;
    const ch = kShelfCrownHeight;
    final crown = Rect.fromLTWH(0, 0, w, ch);
    canvas.drawRect(
      crown,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          const Offset(0, ch),
          <Color>[
            Color.lerp(t.woodLight, lamp, .42)!,
            Color.lerp(t.woodBase, t.woodLight, .30)!,
            t.woodBase,
            Color.lerp(t.woodDark, const Color(0xFF000000), .18)!,
          ],
          const <double>[0, .18, .58, 1],
        ),
    );
    // 顶沿倒角：1.4px 暖亮倒角（左段更亮）
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, 1.4),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          <Color>[
            Color.lerp(t.woodLight, lamp, .72)!.withValues(alpha: .96),
            Color.lerp(t.woodLight, lamp, .55)!.withValues(alpha: .88),
            Color.lerp(t.woodLight, lamp, .28)!.withValues(alpha: .64),
          ],
          const <double>[0, .52, 1],
        ),
    );
    // 倒角下紧贴 1px 暗线：倒角边缘清晰，不再是一道宽光。
    canvas.drawRect(
      Rect.fromLTWH(0, 1.4, w, 1.0),
      Paint()..color = const Color(0x730B0604),
    );
    // 冠板下沿暗收边
    canvas.drawRect(
      Rect.fromLTWH(0, ch - 1.2, w, 1.2),
      Paint()..color = const Color(0xB30B0604),
    );
    // 冠板下的影：8px 收紧，近实远虚
    canvas.drawRect(
      Rect.fromLTWH(0, ch, w, 8),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, ch),
          const Offset(0, ch + 8),
          const <Color>[
            Color(0xB30B0604),
            Color(0x550B0604),
            Color(0x000B0604),
          ],
          const <double>[0, .45, 1],
        ),
    );
  }

  @override
  bool shouldRepaint(covariant WoodShelfPainter old) =>
      old.shelfTheme != shelfTheme ||
      old.theme != theme ||
      old.rowIndex != rowIndex ||
      old.rowHeight != rowHeight;
}
