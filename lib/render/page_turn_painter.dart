import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../debug/debug_flags.dart';
import '../physics/page_turn_physics.dart';
import '../randomness/seeded_rng.dart';
import '../theme/book_theme.dart';
import 'page_text_layer.dart';
import 'leaf_fold.dart';

/// 渲染层看到的翻页状态 = 物理状态 + 手指位置 + 随机种子。
@immutable
class TurnViewState {
  const TurnViewState({
    required this.turn,
    required this.finger,
    required this.seed,
    required this.turnCount,
  });

  final TurnState turn;

  /// 手指位置（页面本地坐标，已换算到「统一折叠空间」）。
  /// 拖动时 = 真实手指；动画中 = 控制器插值；静止时 = null。
  final Offset? finger;

  /// 本次翻页的随机种子（bookId + pageIndex + turnCount 的哈希）。
  final int seed;

  final int turnCount;

  static const TurnViewState idle = TurnViewState(
    turn: TurnState.idle,
    finger: null,
    seed: 0,
    turnCount: 0,
  );
}

/// 2D 折页翻页绘制。
///
/// 几何模型（折叠线法）：
///   A = 页面右下角原始位置，F = 手指当前位置
///   折叠线 = 线段 AF 的垂直平分线
///   折叠线 A 侧的纸被掀起 → 沿折叠线镜像后即为「纸背」区域
///   纸背的折边用 quadraticBezierTo 向外鼓出 r，模拟圆柱卷曲
///
/// 性能约束：阴影只用分层线性渐变（ui.Gradient），**不使用 MaskFilter 模糊**；
/// 折边高光用 1–2px 描边；全部路径为多边形/贝塞尔，无逐像素运算。
class PageTurnPainter extends CustomPainter {
  PageTurnPainter({
    required this.theme,
    required this.flags,
    required this.current,
    required this.next,
    required this.view,
    this.back,
    this.previous,
    this.themeRevision = 0,
  }) : super(repaint: view);

  final BookTheme theme;
  final DebugFlags flags;

  /// 主题视觉变更代际（由阅读页在纸色/墨色/版式等指纹变化时 +1）。
  ///
  /// [BookTheme] 没有值相等，主题实例有可能被缓存复用；只看 `old.theme != theme`
  /// 会在「实例没换但颜色变了」时漏掉重绘。代际变化是硬信号。
  final int themeRevision;

  /// 当前页（正面内容）
  final PageTextLayer current;

  /// 翻开后露出的下一页
  final PageTextLayer next;
  final PageTextLayer? previous;

  /// 折起部分的背面内容（真实书里是反面那一页；可为 null）
  final PageTextLayer? back;

  final ValueListenable<TurnViewState> view;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    final top = math.min(60.0, size.height);
    canvas.clipRect(
        Rect.fromLTRB(0, top, size.width, math.max(top, size.height - 48)));
    _paintPage(canvas, size);
    canvas.restore();
  }

  void _paintPage(Canvas canvas, Size size) {
    final v = view.value;
    final t = v.turn;
    final mirrored = t.direction < 0;

    canvas.save();
    if (mirrored) {
      // 上一页：整个几何镜像，折叠方向从左下角开始
      canvas.translate(size.width, 0);
      canvas.scale(-1, 1);
    }

    final p = t.progress.clamp(0.0, 1.0);
    if (t.phase == TurnPhase.idle || p <= 0.0005) {
      _paintPageContent(canvas, size, current, mirrored);
      canvas.restore();
      return;
    }

    final A = Offset(size.width, size.height);
    final F = v.finger ??
        Offset(A.dx - p * size.width * 2,
            A.dy - math.sin(math.pi * p) * size.height * 0.12);

    final delta = A - F;
    final len = delta.distance;
    if (len < 1.0) {
      _paintPageContent(canvas, size, current, mirrored);
      canvas.restore();
      return;
    }

    // —— 折叠坐标系 ——
    final n = delta / len; // F → A，折叠区在 n 正侧
    final M = (A + F) / 2;
    final d = Offset(n.dy, -n.dx); // 折线方向；局部 y 轴 = n
    final angle = math.atan2(d.dy, d.dx);

    Offset toFold(Offset pt) {
      final r = pt - M;
      return Offset(r.dx * d.dx + r.dy * d.dy, r.dx * n.dx + r.dy * n.dy);
    }

    Offset toScreen(Offset q) => M + d * q.dx + n * q.dy;

    final quad = <Offset>[
      toFold(Offset.zero),
      toFold(Offset(size.width, 0)),
      toFold(Offset(size.width, size.height)),
      toFold(Offset(0, size.height)),
    ];
    final geometry = LeafFold.calculate(Offset.zero & size, F)!;
    final folded = geometry.folded.map(toFold).toList(growable: false);
    final flat = geometry.flat.map(toFold).toList(growable: false);

    var minU = double.infinity;
    var maxU = double.negativeInfinity;
    for (final q in quad) {
      if (q.dx < minU) minU = q.dx;
      if (q.dx > maxU) maxU = q.dx;
    }

    // —— 随机扰动（同一 seed 重绘不变）——
    final rng = SeededRng(v.seed);
    final curlJitter =
        flags.turnRandomness ? rng.jitter(1.0, theme.turnJitter, 1) : 1.0;
    final shadowJitter =
        flags.turnRandomness ? rng.jitter(1.0, theme.turnJitter, 2) : 1.0;
    final lift = math.sin(math.pi * p); // 0 → 1 → 0
    final r = size.width * 0.045 * lift * curlJitter;
    final shadowW = (r * 1.5 + size.width * 0.035) * shadowJitter;
    final alphaCore = (0.22 * lift * shadowJitter).clamp(0.0, 1.0);

    // 1) 底层：翻开后露出的下一页
    _paintPageContent(
        canvas, size, mirrored ? (previous ?? current) : next, mirrored);

    // 2) 当前页未被掀起的部分
    if (flat.length >= 3) {
      canvas.save();
      canvas.clipPath(
        Path()..addPolygon(flat.map(toScreen).toList(), true),
        doAntiAlias: true,
      );
      _paintPageContent(canvas, size, current, mirrored);
      // 受光：纸页掀离书面后朝上的一面迎光微亮（越靠上缘越明显），
      // 落定即回到原纸色，翻页因此有「光跟着纸走」的层次。
      // 只有一层线性渐变矩形，不开新图层、不用模糊。
      if (lift > 0.001) {
        canvas.drawRect(
          Offset.zero & size,
          Paint()
            ..shader = ui.Gradient.linear(
              Offset(0, size.height * 0.02),
              Offset(0, size.height * 0.66),
              <Color>[
                theme.highlightTint.withValues(alpha: 0.055 * lift),
                theme.highlightTint.withValues(alpha: 0),
              ],
            ),
        );
      }
      canvas.restore();
    }

    // 3) 阴影（折叠坐标系内，分层渐变）
    if (flags.pageTurnShadow) {
      canvas.save();
      canvas.translate(M.dx, M.dy);
      canvas.rotate(angle);
      canvas.clipPath(Path()..addPolygon(quad, true));

      // 3a 折痕外侧落在下一页上的阴影
      canvas.drawRect(
        Rect.fromLTRB(minU, 0, maxU, shadowW),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(0, shadowW),
            <Color>[
              theme.shadowTint.withValues(alpha: alphaCore),
              theme.shadowTint.withValues(alpha: 0),
            ],
          ),
      );
      // 3b 更宽更淡的一层，制造柔和边缘
      canvas.drawRect(
        Rect.fromLTRB(minU, 0, maxU, shadowW * 1.9),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(0, shadowW * 1.9),
            <Color>[
              theme.shadowTint.withValues(alpha: alphaCore * 0.35),
              theme.shadowTint.withValues(alpha: 0),
            ],
          ),
      );
      // 3c 纸背压在正面上的阴影
      canvas.drawRect(
        Rect.fromLTRB(minU, -shadowW * 1.4, maxU, 0),
        Paint()
          ..shader = ui.Gradient.linear(
            Offset.zero,
            Offset(0, -shadowW * 1.4),
            <Color>[
              theme.shadowTint.withValues(alpha: alphaCore * 0.9),
              theme.shadowTint.withValues(alpha: 0),
            ],
          ),
      );
      canvas.restore();
    }

    // 4) 纸背
    if (folded.length >= 3) {
      final mirroredPoly =
          folded.map((q) => Offset(q.dx, -q.dy)).toList(growable: false);
      final backPath = _backPath(mirroredPoly, r);

      canvas.save();
      canvas.translate(M.dx, M.dy);
      canvas.rotate(angle);
      canvas.clipPath(backPath, doAntiAlias: true);
      canvas.drawPath(backPath, Paint()..color = theme.paperBack);

      // 4a 背面内容：沿折叠线镜像
      canvas.save();
      canvas.scale(1, -1);
      canvas.rotate(-angle);
      canvas.translate(-M.dx, -M.dy);
      back?.paint(canvas);
      canvas.restore();

      // 4c 圆柱卷曲明暗
      final band = r * 3.0;
      if (band > 0.5) {
        canvas.drawRect(
          Rect.fromLTRB(minU, -band, maxU, 0),
          Paint()
            ..shader = ui.Gradient.linear(
              Offset.zero,
              Offset(0, -band),
              <Color>[
                theme.shadowTint.withValues(alpha: 0.30 * lift),
                theme.highlightTint.withValues(alpha: 0.12 * lift),
                theme.shadowTint.withValues(alpha: 0),
              ],
              const <double>[0.0, 0.28, 1.0],
            ),
        );
        // 卷顶高光
        canvas.drawRect(
          Rect.fromLTRB(minU, 0, maxU, r * 1.2),
          Paint()
            ..shader = ui.Gradient.linear(
              Offset(0, r * 1.2),
              Offset.zero,
              <Color>[
                theme.highlightTint.withValues(alpha: 0.20 * lift),
                theme.highlightTint.withValues(alpha: 0),
              ],
            ),
        );
      }
      canvas.restore();

      // 5) 纸张厚度高光：沿折边两层描边 —— 外层宽而淡的柔光 + 内层窄亮边，
      //    纸边像被灯照出薄薄一层晕，而不是一条生硬的描线。都是矢量描边。
      if (flags.pageThickness) {
        final edge = _foldEdgePath(mirroredPoly, r);
        canvas.save();
        canvas.translate(M.dx, M.dy);
        canvas.rotate(angle);
        canvas.drawPath(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = theme.pageEdgeHighlight * 3.2
            ..strokeCap = StrokeCap.round
            ..color = theme.highlightTint.withValues(alpha: 0.14 * lift),
        );
        canvas.drawPath(
          edge,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = theme.pageEdgeHighlight
            ..strokeCap = StrokeCap.round
            ..color = theme.highlightTint.withValues(alpha: 0.68),
        );
        canvas.restore();
      }
    }

    if (flags.showPhysicsOverlay) {
      _paintDebugOverlay(canvas, M, d, F, t, size);
    }

    canvas.restore();
  }

  void _paintPageContent(
    Canvas canvas,
    Size size,
    PageTextLayer layer,
    bool unmirror,
  ) {
    canvas.save();
    if (unmirror) {
      // 几何被镜像过，内容要反向镜像回来，文字才是正的
      canvas.translate(size.width / 2, 0);
      canvas.scale(-1, 1);
      canvas.translate(-size.width / 2, 0);
    }
    if (view.value.turn.phase == TurnPhase.idle) {
      canvas.drawPicture(layer.picture(size));
    } else {
      layer.drawTurningSheet(canvas, size);
    }
    canvas.restore();
  }

  /// 纸背轮廓：位于 v=0 的折边替换为向外鼓出的二次贝塞尔。
  static Path _backPath(List<Offset> mirroredPoly, double r) {
    final path = Path();
    final m = mirroredPoly.length;
    for (var i = 0; i < m; i++) {
      final a = mirroredPoly[i];
      final b = mirroredPoly[(i + 1) % m];
      if (i == 0) path.moveTo(a.dx, a.dy);
      if (a.dy.abs() < 0.01 && b.dy.abs() < 0.01) {
        // 控制点取 2r → 曲线中点恰好鼓出 r
        path.quadraticBezierTo((a.dx + b.dx) / 2, 2 * r, b.dx, b.dy);
      } else {
        path.lineTo(b.dx, b.dy);
      }
    }
    path.close();
    return path;
  }

  static Path _foldEdgePath(List<Offset> mirroredPoly, double r) {
    final path = Path();
    final m = mirroredPoly.length;
    var started = false;
    for (var i = 0; i < m; i++) {
      final a = mirroredPoly[i];
      final b = mirroredPoly[(i + 1) % m];
      if (a.dy.abs() < 0.01 && b.dy.abs() < 0.01) {
        if (!started) {
          path.moveTo(a.dx, a.dy);
          started = true;
        }
        path.quadraticBezierTo((a.dx + b.dx) / 2, 2 * r, b.dx, b.dy);
      }
    }
    return path;
  }

  void _paintDebugOverlay(
    Canvas canvas,
    Offset M,
    Offset d,
    Offset F,
    TurnState t,
    Size size,
  ) {
    final paint = Paint()
      ..color = theme.inkFaint
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    // 折叠线
    canvas.drawLine(M - d * size.width, M + d * size.width, paint);
    // 手指点
    canvas.drawCircle(F, 6, paint);
    // 速度矢量
    canvas.drawLine(
      F,
      F + Offset(-t.velocity * 40, 0),
      paint..strokeWidth = 2,
    );
    final tp = TextPainter(
      text: TextSpan(
        text: 'p=${t.progress.toStringAsFixed(3)} '
            'v=${t.velocity.toStringAsFixed(2)} ${t.phase.name}',
        style: TextStyle(color: theme.inkFaint, fontSize: 11),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, const Offset(12, 12));
  }

  @override
  bool shouldRepaint(covariant PageTurnPainter old) =>
      old.theme != theme ||
      old.themeRevision != themeRevision ||
      old.flags != flags ||
      old.current != current ||
      old.next != next ||
      old.previous != previous ||
      old.back != back;
}
