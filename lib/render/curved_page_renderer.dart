import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/book_theme.dart';
import 'page_text_layer.dart';

/// A cylindrical sheet, sampled along its width. Each strip projects the
/// cached vector page into camera space, keeping text sharp while it bends.
class CurvedPageRenderer {
  const CurvedPageRenderer();

  void paint(
    Canvas canvas,
    Size size,
    double progress, {
    required PageTextLayer front,
    required BookTheme theme,
    PageTextLayer? back,
    bool mirrored = false,
  }) {
    if (size.isEmpty) return;
    final p = progress.clamp(0.0, 1.0);
    final bend = -.95 * math.sin(math.pi * p);
    final base = math.pi * p;
    final start = base - bend / 2;
    Offset project(double u, double y) {
      final theta = start + bend * u;
      final x = bend.abs() < 1e-6
          ? u * math.cos(start)
          : (math.sin(theta) - math.sin(start)) / bend;
      final z = bend.abs() < 1e-6
          ? -u * math.sin(start)
          : -(math.cos(start) - math.cos(theta)) / bend;
      final perspective = 3.8 / (3.8 + z);
      return Offset(size.width * x * perspective,
          size.height / 2 + (y - size.height / 2) * perspective);
    }

    final strips = defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS
        ? 10
        : 14;
    final top = <Offset>[], bottom = <Offset>[];
    for (var i = 0; i <= strips; i++) {
      top.add(project(i / strips, 0));
      bottom.add(project(i / strips, size.height));
    }
    final outline = Path()..addPolygon([...top, ...bottom.reversed], true);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final lift = math.sin(math.pi * p);
    canvas.drawPath(
        outline
            .shift(Offset(size.width * .018 * lift, size.height * .008 * lift)),
        Paint()..color = theme.shadowTint.withValues(alpha: .16 * lift));
    canvas.drawPath(outline, Paint()..color = theme.paper);

    for (var i = 0; i < strips; i++) {
      final u0 = i / strips, u1 = (i + 1) / strips;
      final a = top[i], b = top[i + 1], c = bottom[i + 1], d = bottom[i];
      final backside = math.cos(start + bend * (u0 + u1) / 2) < 0;
      final reverse = mirrored != backside;
      final x0 = size.width * (reverse ? 1 - u1 : u0);
      final x1 = size.width * (reverse ? 1 - u0 : u1);
      final first = reverse ? b : a, last = reverse ? a : b;
      final lower = reverse ? c : d;
      if ((last.dx - first.dx).abs() < .05) continue;
      final transform = _quadTransform(
          first, last, reverse ? d : c, lower, x0, x1, size.height);
      if (transform == null) continue;
      canvas.save();
      canvas.transform(transform.storage);
      canvas.clipRect(Rect.fromLTRB(x0 - .8, 0, x1 + .8, size.height),
          doAntiAlias: false);
      final layer = backside ? back : front;
      if (layer != null) {
        layer.drawTurningSheet(canvas, size);
      } else {
        canvas.drawRect(Offset.zero & size, Paint()..color = theme.paperBack);
      }
      canvas.restore();
    }
    final bounds = outline.getBounds();
    if (!bounds.isEmpty) {
      canvas.drawPath(
          outline,
          Paint()
            ..shader = LinearGradient(colors: [
              theme.shadowTint.withValues(alpha: .04 * lift),
              theme.shadowTint.withValues(alpha: .17 * lift),
              theme.highlightTint.withValues(alpha: .08 * lift),
            ]).createShader(bounds));
    }
    canvas.drawPath(
        outline,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .8
          ..color = theme.highlightTint.withValues(alpha: .55 * lift));
    canvas.restore();
  }

  /// Maps a source rectangle onto its projected quadrilateral.
  static Matrix4? _quadTransform(Offset a, Offset b, Offset c, Offset d,
      double x0, double x1, double height) {
    final dx1 = b.dx - c.dx, dx2 = d.dx - c.dx;
    final dy1 = b.dy - c.dy, dy2 = d.dy - c.dy;
    final dx3 = a.dx - b.dx + c.dx - d.dx;
    final dy3 = a.dy - b.dy + c.dy - d.dy;
    final determinant = dx1 * dy2 - dx2 * dy1;
    if (determinant.abs() < 1e-8) return null;
    final g = (dx3 * dy2 - dx2 * dy3) / determinant;
    final h = (dx1 * dy3 - dx3 * dy1) / determinant;
    final projection = Matrix4.identity()
      ..setEntry(0, 0, b.dx - a.dx + g * b.dx)
      ..setEntry(0, 1, d.dx - a.dx + h * d.dx)
      ..setEntry(0, 3, a.dx)
      ..setEntry(1, 0, b.dy - a.dy + g * b.dy)
      ..setEntry(1, 1, d.dy - a.dy + h * d.dy)
      ..setEntry(1, 3, a.dy)
      ..setEntry(3, 0, g)
      ..setEntry(3, 1, h);
    final normalize = Matrix4.identity()
      ..setEntry(0, 0, 1 / (x1 - x0))
      ..setEntry(0, 3, -x0 / (x1 - x0))
      ..setEntry(1, 1, 1 / height);
    return projection..multiply(normalize);
  }
}
