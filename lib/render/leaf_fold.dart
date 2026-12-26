import 'dart:typed_data';
import 'dart:ui';

/// Geometry of a folded rectangular leaf in canonical coordinates.
class LeafFold {
  LeafFold._(this.leaf, this.corner, this.finger, this.normal, this.midpoint,
      this.flat, this.folded);

  final Rect leaf;
  final Offset corner, finger, normal, midpoint;
  final List<Offset> flat, folded;

  static LeafFold? calculate(Rect leaf, Offset finger) {
    final corner = leaf.bottomRight;
    final delta = corner - finger;
    final length = delta.distance;
    if (length < 0.01 || !length.isFinite) return null;
    final normal = delta / length;
    final midpoint = (corner + finger) / 2;
    final vertices = [
      leaf.topLeft,
      leaf.topRight,
      leaf.bottomRight,
      leaf.bottomLeft
    ];
    double side(Offset p) =>
        (p.dx - midpoint.dx) * normal.dx + (p.dy - midpoint.dy) * normal.dy;
    List<Offset> clip(bool positive) {
      final out = <Offset>[];
      for (var i = 0; i < vertices.length; i++) {
        final a = vertices[i], b = vertices[(i + 1) % vertices.length];
        final da = side(a), db = side(b);
        final insideA = positive ? da >= 0 : da <= 0;
        final insideB = positive ? db >= 0 : db <= 0;
        if (insideA) out.add(a);
        if (insideA != insideB) out.add(a + (b - a) * (da / (da - db)));
      }
      return out;
    }

    return LeafFold._(
        leaf, corner, finger, normal, midpoint, clip(false), clip(true));
  }

  double signedDistance(Offset p) =>
      (p.dx - midpoint.dx) * normal.dx + (p.dy - midpoint.dy) * normal.dy;

  Offset reflect(Offset p) => p - normal * (2 * signedDistance(p));

  /// Column-major affine reflection for Canvas.transform.
  Float64List get reflection {
    final x = normal.dx, y = normal.dy;
    final d = midpoint.dx * x + midpoint.dy * y;
    return Float64List.fromList([
      1 - 2 * x * x,
      -2 * x * y,
      0,
      0,
      -2 * x * y,
      1 - 2 * y * y,
      0,
      0,
      0,
      0,
      1,
      0,
      2 * d * x,
      2 * d * y,
      0,
      1,
    ]);
  }

  static Path path(List<Offset> points) {
    final p = Path();
    if (points.length >= 3) p.addPolygon(points, true);
    return p;
  }
}
