import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../theme/book_theme.dart';
import '../layout/book_spread.dart';
import '../theme/paper_texture.dart';
import 'texture_store.dart';

/// One continuous finish across the page, controls and system inset areas.
class PaperFinish extends CustomPainter {
  PaperFinish(this.theme,
      {this.bookBounds,
      this.texture = PaperTexture.fine,
      this.themeRevision = 0})
      : super(repaint: TextureStore.revision);

  final BookTheme theme;

  /// 主题视觉变更代际：实例被缓存复用时仍能保证纸面重绘。
  final int themeRevision;
  final Rect? bookBounds;

  /// 纸面质感：素面不叠纸纹，其余按对应贴图叠加明暗纹理。
  final PaperTexture texture;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = bookBounds ?? (Offset.zero & size);
    final paper = TextureStore.paperFor(texture);
    final strength = (theme.fiberStrength.clamp(0.0, 1.0) *
            0.8 *
            texture.strengthScale)
        .clamp(0.0, 1.0);
    if (paper != null && strength > 0.001) {
      final tile = texture.tileScale;
      canvas.drawRect(
          rect,
          Paint()
            ..shader = ui.ImageShader(paper, TileMode.mirror, TileMode.mirror,
                Matrix4.diagonal3Values(tile, tile, 1).storage)
            ..colorFilter = TextureStore.neutralFilter(
                TextureStore.paperMeanFor(texture),
                strength: strength)
            ..blendMode = BlendMode.multiply
            ..filterQuality = FilterQuality.low);
    }
    _paperRelief(canvas, rect);
    if (bookBounds != null || isBookSpread(size)) {
      final bounds = bookBounds ?? rect;
      final x = bounds.center.dx;
      final w = theme.spineThickness * 2.2;
      canvas.drawRect(
          Rect.fromLTRB(x - w, bounds.top, x + w, bounds.bottom),
          Paint()
            ..shader = ui.Gradient.linear(Offset(x - w, 0), Offset(x + w, 0), [
              theme.shadowTint.withValues(alpha: 0),
              theme.shadowTint.withValues(alpha: theme.gutterShadow * 0.16),
              theme.shadowTint.withValues(alpha: theme.gutterShadow * 0.70),
              theme.shadowTint.withValues(alpha: theme.gutterShadow * 0.12),
              theme.shadowTint.withValues(alpha: 0),
            ], const [
              0,
              0.38,
              0.5,
              0.62,
              1
            ]));
      return;
    }
    final width = (theme.spineThickness * 3.2).clamp(1.0, size.width);
    canvas.drawRect(
        Rect.fromLTWH(0, 0, width, size.height),
        Paint()
          ..shader = ui.Gradient.linear(Offset.zero, Offset(width, 0), [
            theme.shadowTint.withValues(alpha: theme.gutterShadow * 0.55),
            theme.shadowTint.withValues(alpha: theme.gutterShadow * 0.13),
            theme.shadowTint.withValues(alpha: 0),
          ], const [
            0,
            0.42,
            1
          ]));
  }

  /// 纸面的边缘压暗与柔和受光。
  ///
  /// 只用两组三色线性渐变（与开书场景同一种渐变程序，不会多编译一份着色器）：
  /// 上、下边缘各压一道极淡的暗部，左、右两侧稍窄一点，让平整的纸面
  /// 看起来有厚度、微微拱起，而不是一张均匀的色块。夜读（深色纸）只留压边。
  void _paperRelief(Canvas canvas, Rect rect) {
    if (rect.isEmpty) return;
    final dark = theme.paper.computeLuminance() < .35;
    final edge = dark ? const Color(0x24000000) : const Color(0x14261B10);
    const clear = Color(0x00000000);
    final inset = (rect.width <= 0) ? 0.05 : (22 / rect.width).clamp(0.0, .1);
    canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(rect.topCenter, rect.bottomCenter,
              [edge, clear, edge], [0, .055, 1]));
    canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.Gradient.linear(rect.centerLeft, rect.centerRight,
              [edge, clear, edge], [0, inset, 1]));
  }

  @override
  bool shouldRepaint(covariant PaperFinish old) =>
      old.theme != theme ||
      old.themeRevision != themeRevision ||
      old.bookBounds != bookBounds ||
      old.texture != texture;
}
