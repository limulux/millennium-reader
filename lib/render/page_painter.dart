import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../debug/debug_flags.dart';
import '../randomness/seeded_rng.dart';
import '../theme/book_theme.dart';
import 'page_text_layer.dart';

/// 油墨噪点贴图：按 theme.ink 生成一张可平铺的小图，全局缓存一份。
///
/// 用 PictureRecorder 画小方块生成，不依赖像素 API，兼容 Impeller。
class InkNoiseTile {
  InkNoiseTile._();

  static final Map<int, ui.Image> _cache = <int, ui.Image>{};

  static ui.Image? forTheme(BookTheme theme) => _cache[theme.ink.toARGB32()];

  /// 预生成。应用启动或主题变化时调用一次。
  static Future<ui.Image> ensure(BookTheme theme) async {
    final key = theme.ink.toARGB32();
    final hit = _cache[key];
    if (hit != null) return hit;

    const size = 128;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const rng = SeededRng(0x5EEDC0DE);
    // 0.5% 级别的噪点：alpha 上限取 theme.inkNoise
    final maxAlpha = theme.inkNoise.clamp(0.0, 0.05);
    for (var i = 0; i < 2600; i++) {
      final x = rng.unit(i * 3) * size;
      final y = rng.unit(i * 3 + 1) * size;
      final a = rng.unit(i * 3 + 2) * maxAlpha;
      canvas.drawRect(
        Rect.fromLTWH(x, y, 1.4, 1.4),
        Paint()..color = theme.ink.withValues(alpha: a),
      );
    }
    final image = await recorder.endRecording().toImage(size, size);
    _cache[key] = image;
    return image;
  }
}

/// 静态单页绘制：纸张 + 书脊凹陷 + 文字 + 油墨噪点 + 页角卷曲 + 选中高亮。
class PagePainter extends CustomPainter {
  PagePainter({
    required this.theme,
    required this.layer,
    required this.flags,
    this.selection,
    this.bookId = 0,
  });

  final BookTheme theme;
  final PageTextLayer layer;
  final DebugFlags flags;

  /// 选中区间（章节正文 UTF-16 偏移）。
  final TextSelection? selection;

  final int bookId;

  @override
  void paint(Canvas canvas, Size size) {
    final pageRect = Offset.zero & size;
    canvas.drawRect(pageRect, Paint()..color = theme.paper);
    paintGutter(canvas, size, theme, 1.0);

    final sel = selection;
    if (sel != null && !sel.isCollapsed) {
      _paintSelection(canvas, sel);
    }

    final noise = flags.inkNoise ? InkNoiseTile.forTheme(theme) : null;
    if (noise != null) {
      // saveLayer + srcATop：噪点只落在有墨的地方，纸面不受影响
      canvas.saveLayer(pageRect, Paint());
      layer.paint(canvas);
      canvas.drawRect(
        pageRect,
        Paint()
          ..shader = ui.ImageShader(
            noise,
            TileMode.repeated,
            TileMode.repeated,
            Matrix4.identity().storage,
          )
          ..blendMode = BlendMode.srcATop,
      );
      canvas.restore();
    } else {
      layer.paint(canvas);
    }

    layer.paintImages(canvas);

    if (flags.cornerCurl) {
      _paintCornerCurl(canvas, size);
    }
  }

  /// 书脊凹陷：左侧内凹渐变阴影。
  static void paintGutter(
    Canvas canvas,
    Size size,
    BookTheme theme,
    double strength,
  ) {
    final w = theme.spineThickness * 2.4;
    final alpha = (theme.gutterShadow * strength).clamp(0.0, 1.0);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, size.height),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          <Color>[
            theme.shadowTint.withValues(alpha: alpha),
            theme.shadowTint.withValues(alpha: alpha * 0.35),
            theme.shadowTint.withValues(alpha: 0),
          ],
          const <double>[0.0, 0.45, 1.0],
        ),
    );
  }

  void _paintSelection(Canvas canvas, TextSelection sel) {
    final rng = SeededRng(bookId ^ sel.baseOffset ^ (sel.extentOffset << 8));
    final irregularity =
        flags.irregularSelection ? theme.selectionIrregularity : 0.0;
    final paint = Paint()..color = theme.selectionColor;

    for (final line in layer.layout.linesInRange(sel.start, sel.end)) {
      final startInLine =
          (sel.start - line.startOffset).clamp(0, line.text.length);
      final endInLine = (sel.end - line.startOffset).clamp(0, line.text.length);
      if (endInLine <= startInLine) continue;

      final slot = line.text.isEmpty ? 0.0 : line.width / line.text.length;
      final left = line.x + slot * startInLine;
      final right = line.x + slot * endInLine;
      final top = line.y + line.height * 0.12;
      final bottom = line.y + line.height * 0.88;

      // 高亮块四边做 ±irregularity 的锯齿，模拟荧光笔/纸面着色的不规则
      final path = Path()..moveTo(left, top);
      const segments = 6;
      for (var i = 1; i <= segments; i++) {
        final t = i / segments;
        path.lineTo(
          left + (right - left) * t,
          top + rng.signed(i * 7 + 1) * irregularity,
        );
      }
      for (var i = segments; i >= 0; i--) {
        final t = i / segments;
        path.lineTo(
          left + (right - left) * t,
          bottom + rng.signed(i * 7 + 2) * irregularity,
        );
      }
      path.close();
      canvas.drawPath(path, paint);
    }
  }

  /// 右下角轻微卷曲，暗示「这里可以翻页」。
  void _paintCornerCurl(Canvas canvas, Size size) {
    final s = size.width * theme.cornerCurl;
    if (s <= 1) return;
    final corner = Offset(size.width, size.height);

    // 1) 卷角投在纸面上的柔和阴影（分层渐变，不用模糊）
    canvas.drawPath(
      Path()
        ..moveTo(corner.dx - s * 1.5, corner.dy)
        ..lineTo(corner.dx, corner.dy - s * 1.5)
        ..lineTo(corner.dx, corner.dy)
        ..close(),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(corner.dx - s * 1.5, corner.dy),
          corner,
          <Color>[
            theme.shadowTint.withValues(alpha: 0),
            theme.shadowTint.withValues(alpha: 0.16),
          ],
        ),
    );

    // 2) 卷起的纸背
    final flap = Path()
      ..moveTo(corner.dx, corner.dy - s)
      ..quadraticBezierTo(
        corner.dx - s * 0.18,
        corner.dy - s * 0.18,
        corner.dx - s,
        corner.dy,
      )
      ..lineTo(corner.dx, corner.dy)
      ..close();
    canvas.drawPath(flap, Paint()..color = theme.paperBack);

    // 3) 卷边高光（纸张厚度）
    canvas.drawPath(
      Path()
        ..moveTo(corner.dx, corner.dy - s)
        ..quadraticBezierTo(
          corner.dx - s * 0.18,
          corner.dy - s * 0.18,
          corner.dx - s,
          corner.dy,
        ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = theme.pageEdgeHighlight
        ..color = theme.highlightTint.withValues(alpha: 0.55),
    );
  }

  @override
  bool shouldRepaint(covariant PagePainter old) =>
      old.theme != theme ||
      old.layer != layer ||
      old.flags != flags ||
      old.selection != selection ||
      old.bookId != bookId;
}
