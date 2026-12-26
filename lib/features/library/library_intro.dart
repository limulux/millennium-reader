part of 'library_screen.dart';

/// —— 冷启动「打开书房」的时间线（毫秒）——
///
/// 台灯亮起 → 木柜层板逐排长出（若书还没加载完就停在这里等）→ 书脊逐本
/// 从层板上立起 → 续读卡 / 排序行 / 导入按钮淡入 → 左上角书架题字从左到右
/// 显现、铅笔最后点亮。所有阶段共用 [_LibraryScreenState._intro] 一个控制器；
/// 数据来得快就一气呵成，来得慢就在书架长好后停着等，不浪费动画也不拖慢。
const int _introTotalMs = 1160;
const int _introLightEndMs = 280;
const int _introShelfStartMs = 70;
const int _introShelfEndMs = 450;

/// 书架长好、书脊开始立起的交界点；加载没完时停在这里等。
const int _introGateMs = _introShelfEndMs;
const int _introBooksEndMs = 850;
const int _introDeckStartMs = 560;
const int _introDeckEndMs = 810;
const int _introSortStartMs = 610;
const int _introSortEndMs = 840;
const int _introFabStartMs = 660;
const int _introFabEndMs = 900;
const int _introTitleStartMs = 850;
const int _introTitleEndMs = 1140;
const int _introIconsStartMs = 940;
const int _introIconsEndMs = 1110;

/// 总时间线里某一段 [startMs, endMs] 的 0→1 进度（未夹缓动）。
double _introPhase(double value, int startMs, int endMs) {
  if (endMs <= startMs) return value * _introTotalMs >= endMs ? 1 : 0;
  return ((value * _introTotalMs - startMs) / (endMs - startMs))
      .clamp(0.0, 1.0);
}

/// 入场时间线：由 LibraryScreen 自己的 Ticker 逐帧推进（卡顿帧封顶），
/// 对外仍是只读 [Animation]，可直接喂给 AnimatedBuilder / CurvedAnimation。
class _IntroTimeline extends Animation<double> with ChangeNotifier {
  double _value = 0;
  AnimationStatus _status = AnimationStatus.dismissed;
  final List<AnimationStatusListener> _statusListeners =
      <AnimationStatusListener>[];

  @override
  double get value => _value;

  @override
  AnimationStatus get status => _status;

  /// 推到新的 0→1 进度；同时维护 status（dismissed / forward / completed）。
  void advance(double next) {
    final v = next.clamp(0.0, 1.0);
    final nextStatus = v <= 0
        ? AnimationStatus.dismissed
        : v >= 1
            ? AnimationStatus.completed
            : AnimationStatus.forward;
    final valueChanged = v != _value;
    final statusChanged = nextStatus != _status;
    _value = v;
    _status = nextStatus;
    if (valueChanged) notifyListeners();
    if (statusChanged) {
      for (final listener
          in List<AnimationStatusListener>.of(_statusListeners)) {
        listener(_status);
      }
    }
  }

  @override
  void addStatusListener(AnimationStatusListener listener) {
    _statusListeners.add(listener);
  }

  @override
  void removeStatusListener(AnimationStatusListener listener) {
    _statusListeners.remove(listener);
  }
}

/// 0→1 进度驱动的淡入 + 位移（可选缩放）；进度到 1 后直接返回 child，
/// 不在树上留下 Opacity / Transform 常驻层。
class _ShelfIntroReveal extends StatelessWidget {
  const _ShelfIntroReveal({
    required this.animation,
    required this.startMs,
    required this.endMs,
    required this.child,
    this.offset = const Offset(0, 10),
    this.scaleFrom = 1.0,
  });

  final Animation<double> animation;
  final int startMs;
  final int endMs;
  final Widget child;
  final Offset offset;
  final double scaleFrom;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final raw = _introPhase(animation.value, startMs, endMs);
          if (raw >= 1) return child!;
          final t = Curves.easeOutCubic.transform(raw);
          // 动画期间把子树隔离成独立图层：每帧只更新透明度 / 位移，
          // 不重画子树（ReadingDeck 的 3D 书与预热层很贵）。
          Widget result = RepaintBoundary(child: child!);
          if (scaleFrom != 1) {
            result = Transform.scale(
              scale: scaleFrom + (1 - scaleFrom) * t,
              child: result,
            );
          }
          if (offset != Offset.zero) {
            result = Transform.translate(
              offset: offset * (1 - t),
              child: result,
            );
          }
          return Opacity(opacity: t, child: result);
        },
      );
}

/// 书架题字显现：文字只按自身实际宽度从左到右被「灯光照出来」，
/// 暖光晕压在裁切边缘上，避免一条生硬的竖切线。
class _ShelfTitleReveal extends StatelessWidget {
  const _ShelfTitleReveal({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: animation,
        child: child,
        builder: (context, child) {
          final raw =
              _introPhase(animation.value, _introTitleStartMs, _introTitleEndMs);
          if (raw >= 1) return child!;
          final t = Curves.easeInOutCubic.transform(raw);
          return ClipRect(
            key: const ValueKey<String>('shelf-title-reveal'),
            clipper: _TitleRevealClipper(t),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Transform.translate(
                  offset: Offset(0, 4 * (1 - t)),
                  child: child,
                ),
                if (t > 0.001 && t < 0.999)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: CustomPaint(painter: _TitleGlowPainter(t)),
                    ),
                  ),
              ],
            ),
          );
        },
      );
}

/// 题字从左到右的裁切：宽度按 [progress] 增长。
class _TitleRevealClipper extends CustomClipper<Rect> {
  const _TitleRevealClipper(this.progress);

  final double progress;

  @override
  Rect getClip(Size size) =>
      Rect.fromLTWH(0, 0, size.width * progress, size.height);

  @override
  bool shouldReclip(covariant _TitleRevealClipper old) =>
      old.progress != progress;
}

/// 题字显现时的灯口暖光：跟着裁切边缘从左往右扫，快扫完时收掉。
class _TitleGlowPainter extends CustomPainter {
  const _TitleGlowPainter(this.progress);

  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final x = size.width * progress;
    final radius = size.height * 1.7;
    final fade =
        progress > .82 ? ((1 - progress) / .18).clamp(0.0, 1.0) : 1.0;
    canvas.save();
    canvas.translate(x, size.height * .55);
    canvas.scale(1.35, 1);
    canvas.drawCircle(
      Offset.zero,
      radius,
      Paint()
        ..shader = ui.Gradient.radial(
          Offset.zero,
          radius,
          <Color>[
            const Color(0xFFFFD9A0).withValues(alpha: .30 * fade),
            const Color(0xFFFFB45E).withValues(alpha: .12 * fade),
            const Color(0x00FFB45E),
          ],
          const <double>[0, .42, 1],
        ),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _TitleGlowPainter old) =>
      old.progress != progress;
}

/// 等待尘埃的单颗参数：位置由 u/v 与相位决定；四档亮度的径向渐变 shader
/// 在 painter 创建时一次做好，逐帧只做平移 + drawCircle。
class _Dust {
  const _Dust({
    required this.u,
    required this.v,
    required this.phase,
    required this.speed,
    required this.radius,
    required this.shaders,
  });

  final double u;
  final double v;
  final double phase;
  final double speed;
  final double radius;
  final List<Shader> shaders;
}

/// 加载慢于书架生长时的等待态：台灯下缓缓浮动的暖色微尘。
/// 只画十几颗径向渐变小点：首尾连续循环，书一到位整层撤掉。
class _WaitingDustPainter extends CustomPainter {
  _WaitingDustPainter({required this.animation, required this.shelfTheme})
      : super(repaint: animation) {
    final lamp = shelfTheme.lamp;
    final rng = math.Random(0x5EED);
    for (var i = 0; i < _count; i++) {
      final u = rng.nextDouble();
      final v = rng.nextDouble();
      final phase = rng.nextDouble() * math.pi * 2;
      final radius = .7 + 1.5 * rng.nextDouble();
      final alphaBase = .10 + .10 * rng.nextDouble();
      final glowRadius = radius * 3.2;
      _dust.add(_Dust(
        u: u,
        v: v,
        phase: phase,
        speed: 1 + (i % 2),
        radius: radius,
        shaders: <Shader>[
          for (final k in const <double>[.45, .65, .85, 1.0])
            ui.Gradient.radial(
              Offset.zero,
              glowRadius,
              <Color>[
                lamp.withValues(alpha: alphaBase * k),
                lamp.withValues(alpha: 0),
              ],
            ),
        ],
      ));
    }
  }

  final Animation<double> animation;
  final ShelfTheme shelfTheme;
  final List<_Dust> _dust = <_Dust>[];

  static const int _count = 14;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final t = animation.value;
    final paint = Paint();
    for (final d in _dust) {
      // 合成角每圈整数倍 2π，循环首尾无缝。
      final angle = d.phase + t * math.pi * 2 * d.speed;
      final x = w * (.06 + .60 * d.u) + 12 * math.sin(angle);
      final y = h * (.08 + .50 * d.v) + 9 * math.cos(angle + d.phase);
      final blink = .45 + .55 * math.sin(angle * 2 + d.phase * 1.3).abs();
      final bucket = blink < .58 ? 0 : blink < .72 ? 1 : blink < .86 ? 2 : 3;
      paint.shader = d.shaders[bucket];
      canvas.save();
      canvas.translate(x, y);
      canvas.drawCircle(Offset.zero, d.radius * 3.2, paint);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _WaitingDustPainter old) =>
      old.shelfTheme != shelfTheme || old.animation != animation;
}
