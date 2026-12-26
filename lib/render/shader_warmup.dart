import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../lighting/ambient_light_overlay.dart' show fragmentProgramProvider;
import '../models/book_data.dart';
import '../shelf/bookshelf.dart' show CoverFinishWarmupPainter;
import '../theme/book_theme.dart';
import 'book_scene_geometry.dart';
import 'book_scene_renderer.dart';
import 'texture_store.dart';

/// 书架空跑预热：在屏幕角落用 1×1 像素真实走一遍「开书三维场景」与
/// 「环境光片元着色器」的绘制。
///
/// 浏览器里 CanvasKit 的 WebGL 着色器程序是懒编译的：第一次用到某种
/// 绘制方式（带纹理的顶点网格、渐变、SkSL 片元着色器）时，驱动会在
/// 主线程同步链接程序，单次阻塞 5–20ms。放在书架静止时触发一遍（框在
/// 1 像素的裁剪区内，用户看不到），首次开书时就能直接命中已缓存程序。
class ShaderWarmup extends ConsumerStatefulWidget {
  const ShaderWarmup({
    super.key,
    required this.book,
    required this.theme,
    this.enabled = true,
  });

  final BookData book;
  final BookTheme theme;

  /// 只有书架首屏落定后才开启预热，避开启动与入场动画。
  final bool enabled;

  @override
  ConsumerState<ShaderWarmup> createState() => _ShaderWarmupState();
}

class _ShaderWarmupState extends ConsumerState<ShaderWarmup> {
  BookSceneTextures? _scene;
  ui.FragmentShader? _shader;
  bool _scenePainted = false;
  bool _ambientPainted = false;
  bool _done = false;
  bool _acquiring = false;

  @override
  void initState() {
    super.initState();
    TextureStore.revision.addListener(_onTextures);
    if (!TextureStore.ready) {
      TextureStore.ensure().then((_) {
        if (mounted) setState(() {});
      });
    }
    _acquireScene();
  }

  void _onTextures() {
    if (mounted) setState(() {});
  }

  void _acquireScene() {
    if (_scene != null || _acquiring) return;
    final cached = BookSceneTextures.retain(widget.book, theme: widget.theme);
    if (cached != null) {
      _scene = cached;
      return;
    }
    _acquiring = true;
    BookSceneTextures.acquire(widget.book, theme: widget.theme).then((scene) {
      _acquiring = false;
      if (!mounted) {
        scene.release();
        return;
      }
      setState(() => _scene = scene);
    }).catchError((Object e) {
      _acquiring = false;
      debugPrint('着色器预热取纹理失败 $e');
    });
  }

  @override
  void didUpdateWidget(covariant ShaderWarmup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.book.id != widget.book.id ||
        oldWidget.theme.paper != widget.theme.paper) {
      _scene?.release();
      _scene = null;
      _scenePainted = false;
      _ambientPainted = false;
      _done = false;
      _acquireScene();
    }
  }

  @override
  void dispose() {
    TextureStore.revision.removeListener(_onTextures);
    _scene?.release();
    super.dispose();
  }

  void _markScene() {
    if (_scenePainted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scenePainted = true;
      _maybeFinish();
    });
  }

  void _markAmbient() {
    if (_ambientPainted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ambientPainted = true;
      _maybeFinish();
    });
  }

  void _maybeFinish() {
    if (!mounted || _done) return;
    if (_scenePainted && _ambientPainted) {
      setState(() => _done = true);
    } else {
      // 另一副绘制可能因为本帧尚未就绪没走上，等下一帧再看。
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_done || !widget.enabled) return const SizedBox.shrink();
    final program = ref.watch(fragmentProgramProvider).asData?.value;
    final paper = TextureStore.paper;
    final scene = _scene;
    if (program == null) return const SizedBox.shrink();
    final shader = _shader ??= program.fragmentShader();
    if (scene == null && paper == null) return const SizedBox.shrink();
    return Stack(children: [
      if (scene != null && !_scenePainted)
        Positioned.fill(
          child: CustomPaint(
            painter: _SceneWarmPainter(
              scene: scene,
              theme: widget.theme,
              onPainted: _markScene,
            ),
          ),
        ),
      if (paper != null && !_ambientPainted)
        Positioned.fill(
          child: CustomPaint(
            painter: _AmbientWarmPainter(
              shader: shader,
              paper: paper,
              onPainted: _markAmbient,
            ),
          ),
        ),
    ]);
  }
}

class _SceneWarmPainter extends CustomPainter {
  _SceneWarmPainter({
    required this.scene,
    required this.theme,
    required this.onPainted,
  });

  final BookSceneTextures scene;
  final BookTheme theme;
  final VoidCallback onPainted;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // 按真实尺寸画一遍三维书：投影后的顶点有足够面积，Skia 才会真正
    // 发出带纹理的顶点绘制（drawVertices）并编译对应程序。
    // 之前缩到 1 个像素里画，面积过小被剔除分支跳过，预热一直没命中。
    // 这个画笔被摆在完全不透明的前景元素下面，用户看不到这层画面。
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final s = math.min(size.width, size.height);
    BookSceneRenderer(
      camera: BookCamera(
        center: Offset(size.width / 2, size.height / 2),
        scale: s * 0.62,
      ),
      // 封壳翻到中间的角度：正面、环衬与页块都可见。
      angle: 1.05,
      textures: scene,
      theme: theme,
    ).paint(canvas, size);
    // 抽出的封面装饰层（压边、书口、渐变高光、圆角抗锯齿）也走一遍。
    CoverFinishWarmupPainter(theme: theme).paint(canvas, size);
    canvas.restore();
    onPainted();
  }

  @override
  bool shouldRepaint(covariant _SceneWarmPainter old) =>
      old.scene != scene || old.theme != theme;
}

class _AmbientWarmPainter extends CustomPainter {
  _AmbientWarmPainter({
    required this.shader,
    required this.paper,
    required this.onPainted,
  });

  final ui.FragmentShader shader;
  final ui.Image paper;
  final VoidCallback onPainted;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    // 参数取「深夜、无阳光、低纸纹」的中性值：即使这 1 像素可见也毫无存在感。
    shader
      ..setFloat(0, size.width)
      ..setFloat(1, size.height)
      ..setFloat(2, 0)
      ..setFloat(3, .5)
      ..setFloat(4, .5)
      ..setFloat(5, 1)
      ..setFloat(6, 0)
      ..setFloat(7, 1)
      ..setFloat(8, 1)
      ..setFloat(9, 1)
      ..setFloat(10, 0)
      ..setFloat(11, 1)
      ..setFloat(12, 1)
      ..setFloat(13, 0)
      ..setFloat(14, .02)
      ..setFloat(15, 1)
      ..setFloat(16, 0)
      ..setFloat(17, TextureStore.paperMean)
      ..setFloat(18, paper.width.toDouble());
    shader.setImageSampler(0, paper);
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawRect(
        Offset.zero & size,
        Paint()
          ..shader = shader
          ..blendMode = BlendMode.multiply);
    canvas.restore();
    onPainted();
  }

  @override
  bool shouldRepaint(covariant _AmbientWarmPainter old) =>
      old.shader != shader || old.paper != paper;
}
