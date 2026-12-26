import 'dart:ui';

/// 一天中的色温关键帧：清晨偏冷、正午偏白、黄昏偏橙。
class SunKeyframe {
  const SunKeyframe(this.hour, this.color, this.strength);

  final double hour;
  final Color color;
  final double strength;
}

const List<SunKeyframe> kSunKeyframes = <SunKeyframe>[
  SunKeyframe(0.0, Color(0xFFB8C4E0), 0.04), // 深夜：几乎无光
  SunKeyframe(5.5, Color(0xFFC9D8F5), 0.08), // 拂晓：冷
  SunKeyframe(8.0, Color(0xFFE8EEFF), 0.16), // 清晨：偏冷
  SunKeyframe(12.0, Color(0xFFFFF7EA), 0.20), // 正午：近白微暖
  SunKeyframe(16.0, Color(0xFFFFEBCF), 0.24), // 午后：暖
  SunKeyframe(18.5, Color(0xFFFFC98F), 0.30), // 黄昏：橙
  SunKeyframe(20.5, Color(0xFFE0A070), 0.08), // 入夜
  SunKeyframe(24.0, Color(0xFFB8C4E0), 0.04),
];

/// 阳光强度峰值（当前关键帧里是黄昏的 0.18）。
///
/// 从关键帧算出来而不是写死：调整关键帧时归一化不会漏改。
final double kMaxSunStrength = kSunKeyframes
    .map((SunKeyframe k) => k.strength)
    .reduce((double a, double b) => a > b ? a : b);

/// 按小时插值出阳光颜色与强度。
({Color color, double strength}) sunAt(double hour) {
  final h = hour % 24.0;
  for (var i = 0; i < kSunKeyframes.length - 1; i++) {
    final a = kSunKeyframes[i];
    final b = kSunKeyframes[i + 1];
    if (h >= a.hour && h <= b.hour) {
      final t = b.hour == a.hour ? 0.0 : (h - a.hour) / (b.hour - a.hour);
      return (
        color: Color.lerp(a.color, b.color, t)!,
        strength: a.strength + (b.strength - a.strength) * t,
      );
    }
  }
  final last = kSunKeyframes.last;
  return (color: last.color, strength: last.strength);
}

/// 太阳在页面上的归一化位置：随时间沿一条弧线移动。
Offset sunCenterAt(double hour) {
  final h = hour % 24.0;
  final dayT = ((h - 6.0) / 12.0).clamp(0.0, 1.0); // 6:00 → 18:00
  final x = 0.12 + 0.76 * dayT;
  final y = 0.34 - 0.22 * (1 - (2 * dayT - 1) * (2 * dayT - 1));
  return Offset(x, y);
}
