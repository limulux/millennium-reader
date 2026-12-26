import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../layout/layout_types.dart';
import '../theme/book_theme.dart';
import 'page_theme_fingerprint.dart';

/// 一页的文本绘制层。
///
/// 性能关键：TextPainter 只在首次绘制某行时 layout 一次并缓存。
/// 翻页动画每帧都会重绘当前页与下一页，如果每帧重新 layout 文本，
/// 中端机必然掉帧。
class PageTextLayer {
  PageTextLayer({
    required this.layout,
    required this._theme,
    this.decodedImages = const <String, ui.Image>{},
  });

  final PageLayout layout;

  BookTheme _theme;

  /// 本层当前使用的主题。切换请走 [updateTheme]，它会把按旧主题录制的
  /// picture / raster / TextPainter 一起作废。
  BookTheme get theme => _theme;

  /// 已解码图片（EPUB 内嵌图）。由外部图片缓存注入，避免 painter 里做解码。
  final Map<String, ui.Image> decodedImages;

  final Map<int, TextPainter> _painters = <int, TextPainter>{};
  ui.Picture? _pagePicture;
  Size? _pictureSize;
  ui.Image? _raster;
  Size? _rasterSize;
  bool _rasterPending = false;
  bool _disposed = false;

  /// 缓存代际：每次作废/换主题递增。
  ///
  /// `toImage` 是异步的（Android/Impeller 上可能跨帧）。换主题时若不作废
  /// 在途任务，旧主题的光栅结果会在完成后写回这一层，表现为「当前页还是
  /// 旧颜色，翻几页才变」。任务完成时比对代际，不匹配就丢弃图片。
  int _generation = 0;

  /// 切换到 [next] 主题；视觉上真的变了才作废缓存并返回 true。
  ///
  /// 复用同一 [PageLayout] 的图层时调用：图层对象可以留着（省掉反复分配），
  /// 但它录过的画面绝不能跨主题复用。
  bool updateTheme(BookTheme next) {
    if (_disposed) return false;
    if (identical(next, _theme)) return false;
    if (pageThemeFingerprint(next) == pageThemeFingerprint(_theme)) {
      _theme = next;
      return false;
    }
    _theme = next;
    invalidate();
    return true;
  }

  /// 作废全部绘制缓存：纸面/墨色 picture、光栅底图、文本行 layout。
  ///
  /// 下一次 [picture] / [paint] 会按当前 [theme] 重新录制。可在主题变化、
  /// 页内图片解码完成等「同一页内容变了」的时候调用。
  void invalidate() {
    _generation++;
    _pagePicture?.dispose();
    _pagePicture = null;
    _pictureSize = null;
    _raster?.dispose();
    _raster = null;
    _rasterSize = null;
    for (final tp in _painters.values) {
      tp.dispose();
    }
    _painters.clear();
    _rasterPending = false;
  }

  @visibleForTesting
  bool get debugHasPicture => _pagePicture != null;

  @visibleForTesting
  bool get debugHasRaster => _raster != null;

  @visibleForTesting
  bool get debugIsDisposed => _disposed;

  /// 是否还没有当前尺寸的光栅底图（静态页可在空闲时再烘焙）。
  bool needsRaster(Size size) =>
      !_disposed && !_rasterPending && !size.isEmpty && (_rasterSize != size);

  /// Rasterize adjacent sheets ahead of a turn to avoid replaying text per strip.
  Future<void> prepareRaster(Size size, double pixelRatio) async {
    if (_disposed || _rasterPending || size.isEmpty || _rasterSize == size) {
      return;
    }
    _rasterPending = true;
    final generation = _generation;
    ui.Picture? scaled;
    try {
      final pixelBudgetScale = math.sqrt(2500000 / (size.width * size.height));
      final scale = math.min(pixelRatio.clamp(1.0, 2.0), pixelBudgetScale);
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder)..scale(scale);
      canvas.drawPicture(picture(size));
      scaled = recorder.endRecording();
      final image = await scaled.toImage(
          (size.width * scale).ceil(), (size.height * scale).ceil());
      // 在途期间若换了主题 / 被作废 / 被销毁，这张图是按旧主题录的，丢弃。
      if (_disposed || generation != _generation) {
        image.dispose();
      } else {
        _raster?.dispose();
        _raster = image;
        _rasterSize = size;
      }
    } catch (_) {
      // The recorded picture remains available if rasterization fails.
    } finally {
      scaled?.dispose();
      // 作废后可能已经排了新一代光栅任务，不要把它的 pending 清掉。
      if (generation == _generation) _rasterPending = false;
    }
  }

  void drawTurningSheet(Canvas canvas, Size size) {
    final raster = _raster;
    if (raster == null || _rasterSize != size) {
      canvas.drawPicture(picture(size));
      return;
    }
    canvas.drawImageRect(
        raster,
        Rect.fromLTWH(0, 0, raster.width.toDouble(), raster.height.toDouble()),
        Offset.zero & size,
        Paint()..filterQuality = FilterQuality.low);
  }

  /// Records the page once so a turning sheet can reuse its text and images.
  ui.Picture picture(Size size) {
    if (_pagePicture != null && _pictureSize == size) return _pagePicture!;
    _pagePicture?.dispose();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..clipRect(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..color = theme.paper);
    paint(canvas);
    paintImages(canvas);
    _pictureSize = size;
    return _pagePicture = recorder.endRecording();
  }

  TextPainter _painterFor(int index, LineBox line) => _painters.putIfAbsent(
        index,
        () => TextPainter(
          text: TextSpan(
            text: line.text,
            style: line.isTitle ? theme.titleStyle : theme.bodyStyle,
          ),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: double.infinity),
      );

  /// 绘制全部文字行。
  void paint(Canvas canvas) {
    for (var i = 0; i < layout.lines.length; i++) {
      final line = layout.lines[i];
      _painterFor(i, line).paint(canvas, Offset(line.x, line.y));
    }
  }

  void paintImages(Canvas canvas) {
    for (final placed in layout.images) {
      final image = decodedImages[placed.image.path];
      if (image == null) {
        // 图片未解码：画占位框，避免布局跳变
        canvas.drawRect(
          placed.rect,
          Paint()..color = theme.paperEdgeTint,
        );
        continue;
      }
      canvas.drawImageRect(
        image,
        Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        placed.rect,
        Paint()..filterQuality = FilterQuality.medium,
      );
    }
  }

  /// 绘制「透光轮廓」：折起的纸背能隐约看到正面文字的镜像。
  ///
  /// 不用模糊滤镜（性能红线），改用一串小矩形近似字形轮廓，
  /// 低 alpha 叠加后视觉上就是模糊的文字影子。
  void paintSilhouette(Canvas canvas, Color color) {
    final paint = Paint()..color = color;
    for (final line in layout.lines) {
      final len = line.text.length;
      if (len == 0) continue;
      final slot = line.width / len;
      if (slot <= 0) continue;
      for (var k = 0; k < len; k++) {
        // 标点/空白处留空，形成字距感
        if (line.text.codeUnitAt(k) == 0x20) continue;
        final h = line.height * 0.52;
        canvas.drawRect(
          Rect.fromLTWH(
            line.x + slot * k + slot * 0.12,
            line.y + line.height * 0.26,
            slot * 0.72,
            h,
          ),
          paint,
        );
      }
    }
  }

  void dispose() {
    _disposed = true;
    invalidate();
  }
}
