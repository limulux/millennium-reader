part of 'spine_painter.dart';

/// 书脊竖排书名的行距 / 列距系数（与字号相乘）。
///
/// 行距从 1.05 放宽到 1.10：汉字之间留一口气，竖排才不像一串挤在一起的
/// 方块；列距 1.18 让多列书的列与列不互相贴住。字号会自动按新系数重算，
/// 仍保证整段不越出可用区域。
const double kSpineLineFactor = 1.10;
const double kSpineColumnFactor = 1.18;

/// 书脊标题区的上下边界（相对书脊高度）。
double spineTitleTop(double height) => height * 0.112;
double spineTitleBottom(double height, bool hasVolume) =>
    height * (hasVolume ? 0.610 : 0.872);

/// 书脊装帧款式：同一本书在烘焙 / 现场绘制、抽出 / 放回时始终一致。
///
/// 只由 [seed]（= staticSeed(book.id, 0)）决定；**不参与**「同系列同底色」
/// 的哈希，所以一套多卷书仍是同色，只是饰线、书头布与小结件略有差别。
enum SpineBindingStyle {
  /// 经典：上下双金线 + 小菱形（两侧小点）。
  classic,

  /// 带饰：更宽的书头布 + 镂空菱形夹点。
  banded,

  /// 书口线：上下双线两端加短竖线（书口线）+ 三连点。
  ruled,
}

/// 由书脊 seed 稳定选一种装帧款式（约三等分）。
SpineBindingStyle spineBindingStyleForSeed(int seed) =>
    SpineBindingStyle.values[
        mix32(seed ^ 0x5B1AD1) % SpineBindingStyle.values.length];

/// 书脊烫金字的墨色：深色布面用暖象牙金，浅赭色布面提亮成象牙白。
///
/// 只用在「字」上；饰线仍走 brass / lamp。比原来的灰黄
/// `lerp(warmLight, brass, .35)` 更暖、更亮一点，但不是塑料亮金。
bool spineClothIsLight(Color base) => base.computeLuminance() > 0.18;

Color spineFoilInk(Color base, Color brass, Color warmLight) {
  if (spineClothIsLight(base)) {
    return Color.lerp(const Color(0xFFFFF3D8), warmLight, .25)!;
  }
  return Color.lerp(const Color(0xFFFFE2A8), brass, .40)!;
}

/// 这本书脊是否还要在底部画独立的卷号数字。
///
/// 部号与卷号同源时（如 `故事 II` → 标签 `故事 第二部`、volume=2），标签里
/// 已经有「第二部」，底部再画一个大大的 2 就重复了：让位给书名，整段高度
/// 按无卷号排版。真正的卷号（第X卷/册/篇/集、Vol.x、上下册，以及
/// `第X部 第Y卷` 里 part != volume 的情况）必须保留底部数字。
bool spineShowsVolumeNumber(SpineTitle title) =>
    title.volume != null &&
    !(title.part != null && title.part == title.volume);

/// 小菱形饰件（brass）。
void paintSpineDiamond(
  Canvas canvas,
  Offset center,
  double radius,
  Color color, {
  double alpha = .6,
  bool hollow = false,
}) {
  if (radius <= 0 || alpha <= 0) return;
  final path = Path()
    ..moveTo(center.dx, center.dy - radius)
    ..lineTo(center.dx + radius, center.dy)
    ..lineTo(center.dx, center.dy + radius)
    ..lineTo(center.dx - radius, center.dy)
    ..close();
  if (hollow) {
    canvas.drawPath(
      path,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(.8, radius * .32)
        ..strokeJoin = StrokeJoin.miter
        ..color = color.withValues(alpha: alpha),
    );
  } else {
    canvas.drawPath(path, Paint()..color = color.withValues(alpha: alpha));
  }
}

/// 小圆点饰件（brass）。
void paintSpineDot(
  Canvas canvas,
  Offset center,
  double radius,
  Color color,
  double alpha,
) {
  if (radius <= 0 || alpha <= 0) return;
  canvas.drawCircle(
    center,
    radius,
    Paint()..color = color.withValues(alpha: alpha),
  );
}
