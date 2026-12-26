import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../layout/layout_types.dart';
import '../../render/image_decode_size.dart';

/// 命中当前页上的插图：返回点击位置所在的图片，后画的图片优先。
///
/// [point] 与 [PageLayout] 使用同一坐标系：竖屏为整页，横屏双页为对页。
/// 图片边沿外扩 [slop] 逻辑像素，手指略偏一点也算点中。
PlacedImage? imageHit(PageLayout layout, Offset point, {double slop = 6}) {
  for (var i = layout.images.length - 1; i >= 0; i--) {
    final placed = layout.images[i];
    if (placed.rect.inflate(slop).contains(point)) return placed;
  }
  return null;
}

/// 点开书页插图后的全屏查看器：双指 / 滚轮缩放、拖动、双击放大、点按关闭。
///
/// 页内图为了省内存按页面尺寸缩小解码；这里用原始字节按更大的目标尺寸
/// 重新解码一次，放大后仍然清晰。
Future<void> showReaderImageViewer(
  BuildContext context, {
  required InlineImage image,
  ui.Image? preview,
}) {
  return Navigator.of(context, rootNavigator: true).push<void>(
    PageRouteBuilder<void>(
      // 不透明路由：查看器铺满后不再绘制底下的阅读页，没有界面透出来，也省一次重绘。
      opaque: true,
      barrierColor: Colors.black,
      transitionDuration: const Duration(milliseconds: 220),
      reverseTransitionDuration: const Duration(milliseconds: 180),
      pageBuilder: (context, animation, secondaryAnimation) => ColoredBox(
        color: const Color(0xFF12100E),
        child: ReaderImageViewer(image: image, preview: preview),
      ),
      transitionsBuilder: (context, animation, secondaryAnimation, child) =>
          FadeTransition(
        opacity: CurvedAnimation(parent: animation, curve: Curves.easeOut),
        child: child,
      ),
    ),
  );
}

class ReaderImageViewer extends StatefulWidget {
  const ReaderImageViewer({super.key, required this.image, this.preview});

  final InlineImage image;

  /// 页内已解码的版本：高清图解码完成前先顶上，避免白屏等待。
  final ui.Image? preview;

  @override
  State<ReaderImageViewer> createState() => _ReaderImageViewerState();
}

class _ReaderImageViewerState extends State<ReaderImageViewer>
    with SingleTickerProviderStateMixin {
  final TransformationController _transform = TransformationController();
  late final AnimationController _zoom = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 220));
  Animation<Matrix4>? _zoomAnimation;

  ui.Image? _image;
  bool _ownsImage = false;
  bool _loading = false;
  bool _failed = false;
  double _scale = 1;

  @override
  void initState() {
    super.initState();
    _image = widget.preview;
    _transform.addListener(_onTransform);
    _zoom.addListener(() {
      final animation = _zoomAnimation;
      if (animation != null) _transform.value = animation.value;
    });
    _loadHighResolution();
  }

  @override
  void dispose() {
    _zoom.dispose();
    _transform.removeListener(_onTransform);
    _transform.dispose();
    if (_ownsImage) _image?.dispose();
    super.dispose();
  }

  void _onTransform() {
    final scale = _transform.value.getMaxScaleOnAxis();
    // 只关心「是否放大」这一状态，避免拖动时每帧 setState。
    final zoomed = scale > 1.02;
    final wasZoomed = _scale > 1.02;
    _scale = scale;
    if (zoomed != wasZoomed) setState(() {});
  }

  Future<void> _loadHighResolution() async {
    final bytes = widget.image.bytes;
    if (bytes == null) {
      if (_image == null) setState(() => _failed = true);
      return;
    }
    setState(() => _loading = true);
    ui.Codec? codec;
    try {
      final target = boundedImageSize(
          widget.image.intrinsicWidth,
          widget.image.intrinsicHeight,
          2560,
          2560,
          maxPixels: 9000000);
      codec = await ui.instantiateImageCodec(bytes,
          targetWidth: target.$1,
          targetHeight: target.$2,
          allowUpscaling: false);
      final frame = await codec.getNextFrame();
      if (!mounted) {
        frame.image.dispose();
        return;
      }
      setState(() {
        _image = frame.image;
        _ownsImage = true;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = _image == null;
      });
    } finally {
      codec?.dispose();
    }
  }

  void _toggleZoom(TapDownDetails details) {
    final current = _transform.value;
    final zoomed = current.getMaxScaleOnAxis() > 1.02;
    final Matrix4 target;
    if (zoomed) {
      target = Matrix4.identity();
    } else {
      const scale = 2.5;
      final focal = details.localPosition;
      target = Matrix4.identity()
        ..translateByDouble(focal.dx, focal.dy, 0.0, 1.0)
        ..scaleByDouble(scale, scale, 1.0, 1.0)
        ..translateByDouble(-focal.dx, -focal.dy, 0.0, 1.0);
    }
    _zoomAnimation = Matrix4Tween(begin: current, end: target).animate(
        CurvedAnimation(parent: _zoom, curve: Curves.easeOutCubic));
    _zoom.forward(from: 0);
  }

  void _handleTap() {
    // 放大后点一下只还原缩放，不关闭；未放大时点按关闭。
    if (_scale > 1.02) {
      _zoomAnimation = Matrix4Tween(
              begin: _transform.value, end: Matrix4.identity())
          .animate(CurvedAnimation(parent: _zoom, curve: Curves.easeOutCubic));
      _zoom.forward(from: 0);
      return;
    }
    Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final image = _image;
    return Material(
      type: MaterialType.transparency,
      child: Stack(children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _handleTap,
            onDoubleTapDown: _toggleZoom,
            onDoubleTap: () {},
            child: image == null
                ? Center(
                    child: _failed
                        ? const _ViewerMessage(
                            icon: Icons.broken_image_outlined,
                            text: '这张图暂时无法显示')
                        : const SizedBox(
                            width: 22,
                            height: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white70)),
                  )
                : InteractiveViewer(
                    transformationController: _transform,
                    minScale: 1,
                    maxScale: 5,
                    boundaryMargin: const EdgeInsets.all(64),
                    clipBehavior: Clip.none,
                    child: SizedBox.expand(
                      child: RawImage(
                        image: image,
                        fit: BoxFit.contain,
                        filterQuality: FilterQuality.high,
                      ),
                    ),
                  ),
          ),
        ),
        // 顶部关闭按钮。
        Positioned(
          top: MediaQuery.paddingOf(context).top + 6,
          left: 6,
          child: IconButton(
            tooltip: '关闭',
            onPressed: () => Navigator.of(context).maybePop(),
            icon: const Icon(Icons.close_rounded, color: Colors.white, size: 24),
            style: IconButton.styleFrom(
              backgroundColor: Colors.black.withValues(alpha: .35),
              minimumSize: const Size(44, 44),
            ),
          ),
        ),
        if (_loading)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 18,
            right: 18,
            child: const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(
                  strokeWidth: 1.8, color: Colors.white54),
            ),
          ),
        Positioned(
          left: 16,
          right: 16,
          bottom: MediaQuery.paddingOf(context).bottom + 16,
          child: IgnorePointer(
            child: Text(
              _scale > 1.02
                  ? '拖动查看细节 · 点一下还原'
                  : '双指或滚轮缩放 · 双击放大 · 点按关闭',
              textAlign: TextAlign.center,
              style: const TextStyle(
                  color: Colors.white60, fontSize: 11.5, letterSpacing: .4),
            ),
          ),
        ),
      ]),
    );
  }
}

class _ViewerMessage extends StatelessWidget {
  const _ViewerMessage({required this.icon, required this.text});
  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: Colors.white54, size: 36),
          const SizedBox(height: 10),
          Text(text,
              style: const TextStyle(color: Colors.white70, fontSize: 13)),
        ],
      );
}
