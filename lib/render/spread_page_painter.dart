import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../debug/debug_flags.dart';
import '../physics/page_turn_physics.dart';
import '../theme/book_theme.dart';
import 'leaf_fold.dart';
import 'page_text_layer.dart';
import 'page_turn_painter.dart';

/// A single physical leaf moves across the binding. Its reverse carries
/// the facing page of the destination spread.
class SpreadPagePainter extends CustomPainter {
  SpreadPagePainter(
      {required this.theme,
      required this.flags,
      required this.current,
      required this.next,
      required this.view,
      this.themeRevision = 0,
      this.previous})
      : super(repaint: view);
  final BookTheme theme;

  /// 主题视觉变更代际，见 [PageTurnPainter.themeRevision]。
  final int themeRevision;
  final DebugFlags flags;
  final PageTextLayer current, next;
  final PageTextLayer? previous;
  final ValueListenable<TurnViewState> view;

  void _orient(Canvas canvas, Size size, bool backwards) {
    if (backwards) {
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }
  }

  void _physical(
      Canvas canvas, Size size, PageTextLayer layer, bool backwards) {
    canvas.save();
    _orient(canvas, size, backwards);
    layer.drawTurningSheet(canvas, size);
    canvas.restore();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final v = view.value;
    final state = v.turn;
    if (state.phase == TurnPhase.idle || state.progress <= 0.0005) {
      current.drawTurningSheet(canvas, size);
      return;
    }
    final half = size.width / 2;
    final backwards = state.direction < 0;
    final target = backwards ? (previous ?? current) : next;
    final p = state.progress.clamp(0.0, 1.0);
    final finger = v.finger ??
        Offset(size.width - p * half * 2,
            size.height - math.sin(math.pi * p) * size.height * 0.12);
    final leaf = Rect.fromLTRB(half, 0, size.width, size.height);
    final fold = LeafFold.calculate(leaf, finger);
    if (fold == null) {
      current.drawTurningSheet(canvas, size);
      return;
    }

    current.drawTurningSheet(canvas, size);
    canvas.save();
    _orient(canvas, size, backwards);

    // The page below is visible only on the moving side.
    canvas.save();
    canvas.clipRect(leaf);
    _physical(canvas, size, target, backwards);
    canvas.restore();

    canvas.save();
    canvas.clipPath(LeafFold.path(fold.flat));
    _physical(canvas, size, current, backwards);
    canvas.restore();

    final lift = math.sin(math.pi * p);
    final shadowWidth = math.max(2.0, half * (0.025 + 0.09 * lift));
    if (flags.pageTurnShadow) {
      final m = fold.midpoint, n = fold.normal;
      final shadow = Paint()
        ..shader = ui.Gradient.linear(m, m + n * shadowWidth, [
          theme.shadowTint.withValues(alpha: 0.25 * lift),
          theme.shadowTint.withValues(alpha: 0.07 * lift),
          theme.shadowTint.withValues(alpha: 0),
        ], const [
          0,
          0.4,
          1
        ]);
      final tangent = Offset(-n.dy, n.dx) * size.longestSide * 3;
      canvas.drawPath(
          Path()
            ..addPolygon([
              m - tangent,
              m + tangent,
              m + tangent + n * shadowWidth,
              m - tangent + n * shadowWidth
            ], true),
          shadow);
    }

    if (fold.folded.length >= 3) {
      // Reflect the leaf around its crease. The destination facing page
      // is mirrored into the original leaf before the reflection.
      canvas.save();
      canvas.transform(fold.reflection);
      canvas.clipPath(LeafFold.path(fold.folded));
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
      _physical(canvas, size, target, backwards);
      canvas.restore();

      final back = LeafFold.path(fold.folded.map(fold.reflect).toList());
      canvas.save();
      canvas.clipPath(back);
      final m = fold.midpoint, n = fold.normal;
      canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..shader = ui.Gradient.linear(
                m - n * shadowWidth, m + n * shadowWidth * 0.25, [
              theme.highlightTint.withValues(alpha: 0),
              theme.highlightTint.withValues(alpha: 0.12 * lift),
              theme.shadowTint.withValues(alpha: 0.19 * lift),
            ], const [
              0,
              0.62,
              1
            ]));
      // 折痕受光：沿翻起纸叶的折边加一层柔光（外宽淡 + 内窄亮），
      // 摊开的双页与单页翻页共用同一种「纸边被灯照亮」的质感。
      // 裁在纸背路径内，光不会溢出纸面；两条矢量描边，零额外图层。
      final tangent = Offset(-n.dy, n.dx);
      final crease = [m - tangent * size.height, m + tangent * size.height];
      canvas.drawLine(
          crease[0],
          crease[1],
          Paint()
            ..strokeWidth = 3.2 * lift + 0.4
            ..strokeCap = StrokeCap.round
            ..color = theme.highlightTint.withValues(alpha: 0.13 * lift));
      canvas.drawLine(
          crease[0],
          crease[1],
          Paint()
            ..strokeWidth = 1.1
            ..strokeCap = StrokeCap.round
            ..color = theme.highlightTint.withValues(alpha: 0.42 * lift));
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant SpreadPagePainter old) =>
      old.theme != theme ||
      old.themeRevision != themeRevision ||
      old.flags != flags ||
      old.current != current ||
      old.next != next ||
      old.previous != previous;
}
