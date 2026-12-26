import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../debug/debug_flags.dart';
import '../randomness/seeded_rng.dart';
import '../render/texture_store.dart';
import '../theme/book_theme.dart';
import 'sun_color.dart';

final fragmentProgramProvider = FutureProvider<ui.FragmentProgram>(
  (ref) => ui.FragmentProgram.fromAsset('shaders/ambient_light.frag'),
);

/// 可平铺的纸纹贴图。
///
/// 优先用 `assets/textures/paper_fiber.png`（实拍质感的纤维贴图）；
/// 贴图缺失或解码失败时回退到程序化噪点，保证阅读器永远能画出来。
class PaperTexture {
  PaperTexture._();

  static ui.Image? get image => TextureStore.paper;

  /// 贴图灰度均值，shader 用它做归一化（贴图只贡献明暗，不改纸色）。
  static double get mean => TextureStore.paperMean;

  static Future<ui.Image> ensure() async {
    await TextureStore.ensure();
    final tex = TextureStore.paper;
    return tex ?? await _procedural();
  }

  /// 程序化兜底：灰度接近 1.0 的细噪点。
  static Future<ui.Image> _procedural() async {
    const size = 256.0;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, size, size),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    const rng = SeededRng(0xA11CE);
    for (var i = 0; i < 9000; i++) {
      final x = rng.unit(i * 4) * size;
      final y = rng.unit(i * 4 + 1) * size;
      final gray = 0.86 + rng.unit(i * 4 + 2) * 0.14;
      final w = 0.6 + rng.unit(i * 4 + 3) * 1.8;
      final v = (gray * 255).round();
      canvas.drawRect(
        Rect.fromLTWH(x, y, w, w),
        Paint()..color = Color.fromARGB(255, v, v, v),
      );
    }
    return recorder.endRecording().toImage(size.toInt(), size.toInt());
  }
}

/// 环境光影叠加层：阅读器最上层的 multiply overlay。
///
/// - 不拦截手势（IgnorePointer）
/// - 关闭或降级为 off 时返回空 widget，零开销
/// - 时间可加速（debug：1 分钟 = 1 天）
class AmbientLightOverlay extends ConsumerStatefulWidget {
  const AmbientLightOverlay({super.key});

  @override
  ConsumerState<AmbientLightOverlay> createState() =>
      _AmbientLightOverlayState();
}

class _AmbientLightOverlayState extends ConsumerState<AmbientLightOverlay> {
  Timer? _timer;
  DateTime _lastTick = DateTime.now();
  final ValueNotifier<int> _repaint = ValueNotifier<int>(0);
  /// 上次真正让全屏 shader 重画时的光影时钟。太阳移动很慢：正常速度下
  /// 每 18 秒（时钟）才重画一次，把待机时的全屏 GPU 重绘降到 1/6；
  /// 调试加速（timeAcceleration > 1）时每个 tick 都画，动画不卡。
  double _lastPaintedClock = 0;

  ui.FragmentShader? _shader;
  ui.Image? _paperTex;

  /// 纸纹贴图的灰度均值与边长（shader 用作归一化与平铺基准）。
  double _paperMean = 1.0;
  double _paperTexSize = 256.0;

  /// 光影时钟（单位：秒，按「一天内的秒数」计）。
  ///
  /// 从**当前真实时刻**起算，而不是从 0 起算 ——
  /// 否则刚进阅读器永远是午夜（hour = 0），色温与真实时间无关。
  double _clock = _nowSecondsOfDay();
  double _seed = 0;

  static double _nowSecondsOfDay() {
    final now = DateTime.now();
    return now.hour * 3600.0 +
        now.minute * 60.0 +
        now.second +
        now.millisecond / 1000.0;
  }

  @override
  void initState() {
    super.initState();
    _lastPaintedClock = _clock;
    // 太阳位置每秒只移动约 0.01°：6 秒检查一次、每 18 秒才重画一次全屏
    // 着色器，观感上与原来 3 秒一次几乎没差别，待机 GPU 唤醒/耗电明显更低。
    _timer = Timer.periodic(const Duration(seconds: 6), (_) => _onTick());
    _load();
  }

  Future<void> _load() async {
    final program = await ref.read(fragmentProgramProvider.future);
    final tex = await PaperTexture.ensure();
    if (!mounted) return;
    setState(() {
      _shader = program.fragmentShader();
      _paperTex = tex;
      // 走程序化兜底时均值为 1（本身就是灰度贴图）
      _paperMean = TextureStore.paper != null ? TextureStore.paperMean : 1.0;
      _paperTexSize = tex.width.toDouble();
      _seed = const SeededRng(0xC0FFEE).unit(1) * 10.0;
    });
  }

  void _onTick() {
    final now = DateTime.now();
    final dt = now.difference(_lastTick).inMicroseconds / 1e6;
    _lastTick = now;
    final flags = ref.read(debugFlagsProvider);
    if (!flags.lighting || flags.lightingTier == ShaderTier.off) return;
    // 切后台时不要继续空转全屏 shader；回前台重置计时避免太阳跳变。
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    if (lifecycle != null && lifecycle != AppLifecycleState.resumed) {
      _lastTick = now;
      return;
    }
    // 加速模式下时间流速按倍率推进
    _clock += dt * flags.timeAcceleration;
    final minGap = flags.timeAcceleration > 1 ? 0.0 : 18.0;
    if (_clock - _lastPaintedClock >= minGap) {
      _lastPaintedClock = _clock;
      // 环境光要真的随时间走：_LightPainter 把 clock 当作构造参数捕获，
      // 只通知旧的 repaint notifier 并不会产生带新 clock 的 painter。
      // 每 18 秒 setState 一次重建 painter（shouldRepaint 比较 clock），
      // 这样太阳位置/色温才真的在变，又不至于持续整屏重绘。
      setState(() {});
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    _repaint.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final flags = ref.watch(debugFlagsProvider);
    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;
    final shader = _shader;
    final tex = _paperTex;

    if (!flags.lighting ||
        flags.lightingTier == ShaderTier.off ||
        shader == null ||
        tex == null) {
      return const SizedBox.shrink();
    }

    return IgnorePointer(
      child: CustomPaint(
        painter: _LightPainter(
          shader: shader,
          paperTex: tex,
          paperMean: _paperMean,
          paperTexSize: _paperTexSize,
          theme: theme,
          tier: flags.lightingTier,
          clock: _clock,
          seed: _seed,
          repaint: _repaint,
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _LightPainter extends CustomPainter {
  _LightPainter({
    required this.shader,
    required this.paperTex,
    required this.paperMean,
    required this.paperTexSize,
    required this.theme,
    required this.tier,
    required this.clock,
    required this.seed,
    required Listenable repaint,
  }) : super(repaint: repaint);

  final ui.FragmentShader shader;
  final ui.Image paperTex;
  final double paperMean;
  final double paperTexSize;
  final BookTheme theme;
  final ShaderTier tier;
  final double clock;
  final double seed;

  @override
  void paint(Canvas canvas, Size size) {
    // 加速模式下 clock 直接当作「秒」，1 分钟 = 1 天时 hour 走得很快
    final hour = (clock / 3600.0) % 24.0;
    final sun = sunAt(hour);
    final center = sunCenterAt(hour);
    final color = sun.color;

    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, clock)
      ..setFloat(3, center.dx)
      ..setFloat(4, center.dy)
      ..setFloat(5, size.longestSide * theme.sunRadiusRatio) // 阳光半径
      ..setFloat(6, sun.strength)
      ..setFloat(7, color.r)
      ..setFloat(8, color.g)
      ..setFloat(9, color.b)
      // 树影透明度：阳光越强影子越实，落在 theme 给定的区间内
      ..setFloat(
        10,
        theme.leafShadowMin +
            (theme.leafShadowMax - theme.leafShadowMin) *
                (sun.strength / kMaxSunStrength).clamp(0.0, 1.0),
      )
      ..setFloat(11, theme.leafScale)
      ..setFloat(12, theme.spineThickness * 3.0)
      ..setFloat(13, 0.0)
      ..setFloat(14, 0.0)
      ..setFloat(15, tier == ShaderTier.full ? 1.0 : 0.0)
      ..setFloat(16, seed)
      ..setFloat(17, paperMean)
      ..setFloat(18, paperTexSize);
    shader.setImageSampler(0, paperTex);

    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = shader
        ..blendMode = BlendMode.multiply,
    );
  }

  @override
  bool shouldRepaint(covariant _LightPainter old) =>
      old.tier != tier ||
      old.theme != theme ||
      old.paperTex != paperTex ||
      old.paperMean != paperMean ||
      old.paperTexSize != paperTexSize ||
      old.clock != clock;
}
