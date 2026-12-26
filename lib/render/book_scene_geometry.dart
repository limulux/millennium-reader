import 'dart:math' as math;
import 'dart:ui';

/// Book coordinates use height = 1. Positive z points away from the camera.
class BookPoint {
  const BookPoint(this.x, this.y, this.z);
  final double x, y, z;

  BookPoint lerp(BookPoint other, double t) => BookPoint(
        x + (other.x - x) * t,
        y + (other.y - y) * t,
        z + (other.z - z) * t,
      );
}

class BookCamera {
  /// 三角函数在构造时算一次。
  ///
  /// 每一帧都要投影数百个顶点，如果每个点都调用 sin/cos 计算同一组
  /// yaw / pitch，浏览器里会白白吃掉大量 CPU。这里缓存下来，[view]
  /// 与 [project] 只剩乘加运算。
  BookCamera({
    required this.center,
    required this.scale,
    this.yaw = 0,
    this.pitch = 0,
    this.focalLength = 4,
  })  : _cosYaw = math.cos(yaw),
        _sinYaw = math.sin(yaw),
        _cosPitch = math.cos(pitch),
        _sinPitch = math.sin(pitch);

  final Offset center;
  final double scale, yaw, pitch, focalLength;
  final double _cosYaw, _sinYaw, _cosPitch, _sinPitch;

  BookPoint view(BookPoint p) {
    final x = p.x * _cosYaw + p.z * _sinYaw;
    final z = -p.x * _sinYaw + p.z * _cosYaw;
    return BookPoint(x, p.y * _cosPitch - z * _sinPitch,
        p.y * _sinPitch + z * _cosPitch);
  }

  Offset project(BookPoint p) {
    final x = p.x * _cosYaw + p.z * _sinYaw;
    final z = -p.x * _sinYaw + p.z * _cosYaw;
    final vy = p.y * _cosPitch - z * _sinPitch;
    final vz = p.y * _sinPitch + z * _cosPitch;
    final factor = scale * focalLength / (focalLength + vz);
    return Offset(center.dx + x * factor, center.dy + vy * factor);
  }
}

/// A rigid front board hinged at the left edge of the page block.
class BookSceneGeometry {
  const BookSceneGeometry({this.width = .70, this.thickness = .085});
  final double width, thickness;

  BookPoint coverPoint(double u, double v, double angle, {double depth = 0}) {
    final x = u * width;
    return BookPoint(-width / 2 + x * math.cos(angle) + depth * math.sin(angle),
        v - .5, -.008 - x * math.sin(angle) + depth * math.cos(angle));
  }

  List<BookPoint> plane(double z) => [
        BookPoint(-width / 2, -.5, z),
        BookPoint(width / 2, -.5, z),
        BookPoint(width / 2, .5, z),
        BookPoint(-width / 2, .5, z),
      ];
}
