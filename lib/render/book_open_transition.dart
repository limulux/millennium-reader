import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/book_data.dart';
import '../theme/book_theme.dart';
import 'book_scene_geometry.dart';
import 'book_scene_renderer.dart';

/// 某一时刻书本场景的姿态。开书动画与后台预热共用同一套计算，
/// 保证预热渲染的是与真实动画完全相同的投影路径。
class BookScenePose {
  const BookScenePose({
    required this.camera,
    required this.angle,
    required this.travel,
    required this.open,
    required this.reveal,
  });
  final BookCamera camera;
  final double angle;
  final double travel;
  final double open;
  final double reveal;
}

BookScenePose bookScenePose({
  required double t,
  required Size size,
  required Rect source,
  Rect? target,
  bool turnToSpine = false,
}) {
  final progress = t.clamp(0.0, 1.0);
  double smooth(double a, double b) =>
      Curves.easeInOutCubic.transform(((progress - a) / (b - a)).clamp(0.0, 1.0));
  final travel = smooth(0, .50);
  final open = smooth(.18, .84);
  final reveal = smooth(.80, .965);
  final destination = target ?? source;
  final height = math.min(size.height * .82, size.width * .90 / .70);
  // 窄屏上封壳打开时镜头向后拉，给摊开的书页留出空间。
  final spreadHeight = math.min(height, size.width * .92 / 1.40);
  final scale =
      (destination.height * (1 - travel) + height * travel) * (1 - open) +
          spreadHeight * open;
  final center =
      Offset.lerp(destination.center, size.center(Offset.zero), travel)! +
          Offset(.35 * scale * open, 0);
  // 合书归位：越接近书架，书本越转成书脊朝外（侧身插回槽位），
  // 落点宽度正好收成书脊的厚度，而不是整张封面横着撞向左边缘。
  final yaw = .24 * math.sin(math.pi * travel) +
      .10 * open -
      (turnToSpine ? (math.pi / 2) * (1 - travel) : 0.0);
  final camera = BookCamera(
      center: center,
      scale: scale,
      yaw: yaw,
      pitch: .18 * math.sin(math.pi * travel) + .06 * open);
  return BookScenePose(
    camera: camera,
    angle: math.pi * .97 * open,
    travel: travel,
    open: open,
    reveal: reveal,
  );
}

/// Moves the same book from its shelf slot through a projected 3D scene,
/// opens the cover and cross-fades into the live reader — and plays the whole
/// thing backwards when the reader route is popped.
///
/// 关键时序（t 为路由动画进度，正向 0→1，反向 1→0）：
/// - 0.00–0.50：书本从书架位置飞到屏幕中央（lift + travel）
/// - 0.18–0.84：封壳绕书脊翻开，镜头轻微后拉
/// - 0.80–0.965：阅读内容淡入并盖住场景；之后保持不透明直到 t=1
/// - 0.46 起：预先挂载阅读页（此时完全透明），把首帧分页/布局的开销
///   藏在翻书动画中段，避免在淡入瞬间卡一帧
///
/// 纹理走 [BookSceneTextures] 缓存：命中时 initState 同步取到，第一帧就是
/// 带封面的三维书；没命中时先以平面封面顶上，纹理就绪后无缝替换。
class BookOpenTransition extends StatefulWidget {
  const BookOpenTransition(
      {super.key,
      required this.animation,
      required this.source,
      required this.book,
      required this.cover,
      required this.child,
      this.returnTarget,
      this.theme = BookTheme.standard,
      this.onOpenHaptic});

  final Animation<double> animation;
  final Rect source;

  /// 反向（合书返回）时的落点：书架上的书脊位置。为空则退回 [source]。
  final Rect? returnTarget;
  final BookData book;
  final Widget cover;
  final Widget child;
  final VoidCallback? onOpenHaptic;

  /// 当前阅读纸色：让打开/合上的书页和舞台跟随夜读等纸色。
  final BookTheme theme;

  @override
  State<BookOpenTransition> createState() => _BookOpenTransitionState();
}

class _BookOpenTransitionState extends State<BookOpenTransition> {
  bool _feltOpen = false;
  BookSceneTextures? _textures;
  int _textureGeneration = 0;
  bool _childWarm = false;

  /// 阅读内容从哪一刻起预先挂载（不可见，仅构建与布局）。
  static const double _warmAt = .46;

  @override
  void initState() {
    super.initState();
    widget.animation.addListener(_tick);
    _textures = BookSceneTextures.retain(widget.book, theme: widget.theme);
    if (_textures == null) _prepare();
  }

  Future<void> _prepare() async {
    final generation = ++_textureGeneration;
    try {
      // acquire 返回时带一份引用，换下旧纹理后归还旧引用。
      final textures =
          await BookSceneTextures.acquire(widget.book, theme: widget.theme);
      if (!mounted || generation != _textureGeneration) {
        textures.release();
        return;
      }
      final old = _textures;
      setState(() => _textures = textures);
      old?.release();
    } catch (e) {
      debugPrint('Book texture preparation failed: $e');
    }
  }

  @override
  void didUpdateWidget(covariant BookOpenTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation) {
      oldWidget.animation.removeListener(_tick);
      widget.animation.addListener(_tick);
    }
    if (oldWidget.book.id != widget.book.id) {
      _feltOpen = false;
      _childWarm = false;
      _textures?.release();
      _textures = BookSceneTextures.retain(widget.book, theme: widget.theme);
      if (_textures == null) {
        _prepare();
      } else {
        _textureGeneration++;
      }
      return;
    }
    // 纸色变化（如阅读中切到夜读）：先用新纸色的缓存；没有则后台重烘，
    // 期间保留旧纹理，合书时不会出现无贴图的书页。
    final themeChanged = oldWidget.theme.paper != widget.theme.paper ||
        oldWidget.theme.ink != widget.theme.ink ||
        oldWidget.theme.paperBack != widget.theme.paperBack ||
        oldWidget.theme.paperEdgeTint != widget.theme.paperEdgeTint;
    if (themeChanged) {
      final cached =
          BookSceneTextures.retain(widget.book, theme: widget.theme);
      if (cached != null) {
        final old = _textures;
        _textures = cached;
        _textureGeneration++;
        old?.release();
      } else {
        _prepare();
      }
    }
  }

  void _tick() {
    if (widget.animation.status == AnimationStatus.forward &&
        widget.animation.value >= .48 &&
        !_feltOpen) {
      _feltOpen = true;
      widget.onOpenHaptic?.call();
    }
  }

  @override
  void dispose() {
    widget.animation.removeListener(_tick);
    _textures?.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: widget.animation,
        child: widget.child,
        builder: (context, child) =>
            LayoutBuilder(builder: (context, constraints) {
          final size = constraints.biggest;
          final t = widget.animation.value.clamp(0.0, 1.0);
          if (t >= 1) return child!;

          // 反向落点：书架上的书脊位置（不在视口内时退回打开位置）。
          final target =
              widget.animation.status == AnimationStatus.reverse &&
                      widget.returnTarget != null
                  ? widget.returnTarget!
                  : widget.source;

          if (t >= _warmAt) _childWarm = true;

          final turnToSpine = widget.animation.status ==
                  AnimationStatus.reverse &&
              widget.returnTarget != null;
          final pose = bookScenePose(
              t: t,
              size: size,
              source: widget.source,
              target: target,
              turnToSpine: turnToSpine);
          final open = pose.open;
          final reveal = pose.reveal;
          // 阅读页淡入用「快进慢收」：前段迅速盖住三维书本，叠影（两张画面
          // 同时半透明）只存在于极短的一瞬；后段透明度缓收，落定不再突变。
          final revealFade = 1 - (1 - reveal) * (1 - reveal);
          final travel = pose.travel;
          final center = pose.camera.center;
          final scale = pose.camera.scale;
          final textures = _textures;
          final fallback = textures == null && open < .35;

          return Stack(fit: StackFit.expand, children: [
            // 舞台底色：跟着书一起出现、一起退场，边缘不会突然闪白。
            ColoredBox(
                color: widget.theme.paper.withValues(alpha: .96 * travel)),
            if (!fallback)
              CustomPaint(
                  painter: BookSceneRenderer(
                      camera: pose.camera,
                      angle: pose.angle,
                      theme: widget.theme,
                      textures: textures)),
            if (fallback)
              // 纹理未就绪：先用平面封面按同一相机位置顶上，避免开天窗。
              Positioned.fromRect(
                rect: Rect.fromCenter(
                    center: center, width: scale * .70, height: scale),
                child: IgnorePointer(child: widget.cover),
              ),
            if (_childWarm)
              Positioned.fill(
                child: IgnorePointer(
                  ignoring: reveal < 1,
                  child: Opacity(
                    opacity: revealFade,
                    // 镜头推近：淡入时阅读页从 0.986 轻推到 1.0，避免两张
                    // 画面纯叠化的「重影」感。只是变换 + 透明度，页面本身
                    // 在 RepaintBoundary 里不重绘，读页期间零额外开销。
                    child: Transform.scale(
                      scale: 0.986 + 0.014 * revealFade,
                      child: RepaintBoundary(child: child),
                    ),
                  ),
                ),
              ),
          ]);
        }),
      );
}
