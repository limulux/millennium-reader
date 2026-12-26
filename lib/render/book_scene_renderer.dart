import 'dart:collection';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../models/book_data.dart';
import '../import/image_header_size.dart';
import '../shelf/cover_design.dart';
import '../shelf/spine_title.dart';
import '../theme/book_theme.dart';
import '../theme/shelf_theme.dart';
import 'book_scene_geometry.dart';
import 'image_decode_size.dart';

/// 打开 / 合上书本时用到的纹理：封面位图、并排内页（扉页）位图，以及
/// 把这两个矩形贴到三维四边形上所需的网格拓扑。
///
/// 纹理会按「书 + 阅读纸色」缓存并引用计数：第二次打开同一本书零等待，
/// 合书时也不会重新解码；只有缓存被换出且没有动画在用时才真正释放显存。
class BookSceneTextures {
  BookSceneTextures._(this.cover, this.title, this.endpaper, this.geometry,
      this.spineColor) {
    coverUv = _buildUv(cover, crop: true, aspect: geometry.width);
    titleUv = _buildUv(title, crop: false, aspect: geometry.width);
    endpaperUv = _buildUv(endpaper, crop: false, aspect: geometry.width);
  }

  final ui.Image cover, title;
  /// 封壳内衬（环衬）：翻开封壳后朝上的那一面，不再是一块空白的米色。
  final ui.Image endpaper;
  final BookSceneGeometry geometry;

  /// 与书架上这本书的书脊同色：合书归位时书本转成书脊朝外，颜色对得上。
  final Color spineColor;
  late final List<Offset> coverUv;
  late final List<Offset> titleUv;
  late final List<Offset> endpaperUv;
  late final ui.ImageShader coverShader = _shader(cover);
  late final ui.ImageShader titleShader = _shader(title);
  late final ui.ImageShader endpaperShader = _shader(endpaper);

  static ui.ImageShader _shader(ui.Image image) => ui.ImageShader(
      image, TileMode.clamp, TileMode.clamp, Matrix4.identity().storage);

  /// 透视贴图用的网格：板面被透视压扁后再做仿射贴图会错位，
  /// 所以切成 8×10 个小三角，逐顶点投影。三角形越少 CPU 越轻，
  /// 8×10 已经看不出折线。
  static const int cols = 8, rows = 10;

  static final List<int> indices = _buildIndices();

  static List<int> _buildIndices() {
    final out = <int>[];
    for (var y = 0; y < rows; y++) {
      for (var x = 0; x < cols; x++) {
        final i = y * (cols + 1) + x;
        out.addAll([i, i + 1, i + cols + 1, i + 1, i + cols + 2, i + cols + 1]);
      }
    }
    return List<int>.unmodifiable(out);
  }

  static List<Offset> _buildUv(ui.Image image,
      {required bool crop, required double aspect}) {
    final imageAspect = image.width / image.height;
    final cropW = crop && imageAspect > aspect
        ? image.height * aspect
        : image.width.toDouble();
    final cropH = crop && imageAspect < aspect
        ? image.width / aspect
        : image.height.toDouble();
    final left = (image.width - cropW) / 2;
    final top = (image.height - cropH) / 2;
    final uv = <Offset>[];
    for (var y = 0; y <= rows; y++) {
      for (var x = 0; x <= cols; x++) {
        uv.add(Offset(left + (x / cols) * cropW, top + (y / rows) * cropH));
      }
    }
    return List<Offset>.unmodifiable(uv);
  }

  // ---------------------------------------------------------------------------
  // 缓存
  // ---------------------------------------------------------------------------

  static const int _maxCached = 10;
  static final LinkedHashMap<String, BookSceneTextures> _cache =
      LinkedHashMap<String, BookSceneTextures>();
  static final Map<String, Future<BookSceneTextures>> _inflight = {};

  static String _key(BookData book, BookTheme theme) => '${book.id}|'
      '${book.title.hashCode}|${book.title.length}|'
      '${identityHashCode(book.coverBytes)}|${book.coverBytes?.length ?? 0}|'
      '${theme.paper.toARGB32()}|${theme.ink.toARGB32()}|'
      '${theme.paperBack.toARGB32()}|${theme.paperEdgeTint.toARGB32()}';

  int _refs = 0;
  bool _retired = false;

  /// 同步取用已缓存的纹理，并为调用方持有一份引用；未命中返回 null。
  ///
  /// 命中时把条目移到队尾（最近使用），以后淘汰的是最久没用的那本。
  static BookSceneTextures? retain(BookData book,
      {BookTheme theme = BookTheme.standard}) {
    final key = _key(book, theme);
    final hit = _cache.remove(key);
    if (hit == null) return null;
    hit._refs++;
    _cache[key] = hit;
    return hit;
  }

  /// 只读查询缓存里是否有现成纹理（不增加引用）。
  static bool isReady(BookData book,
          {BookTheme theme = BookTheme.standard}) =>
      _cache.containsKey(_key(book, theme));

  /// 取得一份带引用的纹理：命中缓存立即返回，否则解码并写入缓存。
  ///
  /// 调用方用完后必须调用 [release]。
  static Future<BookSceneTextures> acquire(BookData book,
      {BookTheme theme = BookTheme.standard}) async {
    final key = _key(book, theme);
    final hit = retain(book, theme: theme);
    if (hit != null) return hit;
    final created = await _inflight.putIfAbsent(
      key,
      () => _create(book, theme: theme).whenComplete(() {
        // 注意用块体：箭头函数会把 remove 返回的 Future 当成返回值，
        // whenComplete 会去等「自己」，整个 Future 永远不结束。
        _inflight.remove(key);
      }),
    );
    // 并发等待同一份纹理的调用方：后到的复用先到者写入缓存的那一份。
    final existing = _cache[key];
    if (existing != null) {
      existing._refs++;
      _cache.remove(key);
      _cache[key] = existing;
      if (!identical(existing, created) && created._refs == 0) {
        // created 已被别人放进缓存，无需释放。
      }
      return existing;
    }
    created._refs++;
    _cache[key] = created;
    _trimCache();
    return created;
  }

  /// 预热：解码并放进缓存，但不持有引用；界面上打开时可直接取用。
  static Future<void> warm(BookData book,
      {BookTheme theme = BookTheme.standard}) async {
    if (isReady(book, theme: theme)) return;
    final textures = await acquire(book, theme: theme);
    textures.release();
  }

  static void _trimCache() {
    if (_cache.length <= _maxCached) return;
    final removable =
        _cache.entries.where((e) => e.value._refs == 0).map((e) => e.key).toList();
    var excess = _cache.length - _maxCached;
    for (final key in removable) {
      if (excess <= 0) break;
      final value = _cache.remove(key);
      if (value == null) continue;
      value._retired = true;
      if (value._refs == 0) value.dispose();
      excess--;
    }
  }

  /// 归还一份引用；如果这期间已被换出缓存，则在这里真正释放。
  void release() {
    if (_refs <= 0) return;
    _refs--;
    if (_refs == 0 && _retired) dispose();
  }

  // ---------------------------------------------------------------------------
  // 纹理生成
  // ---------------------------------------------------------------------------

  /// 直接生成一份不缓存的纹理（测试或特殊场景使用；调用方自行 dispose）。
  static Future<BookSceneTextures> create(BookData book,
      {BookTheme theme = BookTheme.standard}) {
    return _create(book, theme: theme);
  }

  static Future<BookSceneTextures> _create(BookData book,
      {required BookTheme theme}) async {
    ui.Image? cover;
    if (book.coverBytes != null) {
      try {
        final dimensions = imageHeaderSize(book.coverBytes!);
        final target = boundedImageSize(
            dimensions.$1.toDouble(), dimensions.$2.toDouble(), 800, 1100);
        final codec = await ui.instantiateImageCodec(book.coverBytes!,
            targetWidth: dimensions.$1 > 0 ? target.$1 : 640,
            targetHeight: dimensions.$2 > 0 ? target.$2 : null,
            allowUpscaling: false);
        try {
          cover = (await codec.getNextFrame()).image;
        } finally {
          codec.dispose();
        }
      } catch (_) {/* Use the printed fallback cover. */}
    }
    // 无封面书：3D 开书里的封面与书架统一封面共用同一套绘制，
    // 不再退回「按书脊配色涂一块纯色 + 白字」的旧兜底。
    cover ??= await _printCover(book, theme: theme);
    final title = await _print(book, cover: false, theme: theme);
    final endpaper = await _printEndpaper(theme);
    const shelf = ShelfTheme.standard;
    // 与书架上的书脊同一套配色：同一系列同色。
    final spineColor = shelfBaseColor(shelf, book);
    return BookSceneTextures._(cover, title, endpaper,
        const BookSceneGeometry(), spineColor);
  }

  static Future<ui.Image> _print(BookData book,
      {required bool cover, required BookTheme theme}) async {
    const width = 560, height = 800;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final palette = ShelfTheme.standard.palette;
    canvas.drawColor(
        cover ? palette[book.id % palette.length] : theme.paper,
        BlendMode.src);
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..color = cover
          ? const Color(0x66FFFFFF)
          : theme.inkFaint.withValues(alpha: .35);
    canvas.drawRect(
        const Rect.fromLTWH(24, 24, width - 48, height - 48), border);
    void printLine(String text, double y, double fontSize, Color color) {
      final p = TextPainter(
        text: TextSpan(
            text: text,
            style: TextStyle(
                fontFamily: 'NotoSerifSC',
                fontSize: fontSize,
                color: color,
                height: 1.4)),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
        maxLines: 5,
      )..layout(maxWidth: width - 100);
      p.paint(canvas, Offset((width - p.width) / 2, y));
      p.dispose();
    }

    final ink = cover ? Colors.white : theme.ink;
    printLine(book.title, height * .34, 32, ink);
    printLine(book.author, height * .67, 21, ink);
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  /// 无封面书的 3D 封面：与书架统一封面同源（[CoverDesign.paintDefault]）。
  static Future<ui.Image> _printCover(BookData book,
      {required BookTheme theme}) async {
    const width = 560, height = 800;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    CoverDesign.paintDefault(
      canvas,
      Offset.zero & const Size(560, 800),
      title: book.title,
      author: book.author,
      seed: book.id,
      fontFamily: theme.fontFamily,
    );
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  /// 封壳内侧的环衬：与纸色同调的底，压一层很淡的点阵、双线边框和一枚
  /// 朱砂色小藏书印。翻开封壳时看到的是它，而不是一块空纸。
  static Future<ui.Image> _printEndpaper(BookTheme theme) async {
    const width = 560, height = 800;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawColor(theme.paperBack, BlendMode.src);
    final ink = theme.ink;
    // 点阵：太淡会看不见，太浓会抢正文；在环衬上只做若隐若现的肌理。
    final dot = Paint()..color = ink.withValues(alpha: .075);
    const step = 40.0;
    for (var y = 70.0; y <= height - 70; y += step) {
      for (var x = 70.0; x <= width - 70; x += step) {
        final offset = ((y - 70) / step).round().isOdd ? step / 2 : 0.0;
        canvas.drawCircle(Offset(x + offset, y), 1.1, dot);
      }
    }
    // 双线边框
    final outer = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = ink.withValues(alpha: .26);
    final inner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .9
      ..color = ink.withValues(alpha: .34);
    canvas.drawRect(const Rect.fromLTWH(30, 30, width - 60, height - 60), outer);
    canvas.drawRect(const Rect.fromLTWH(42, 42, width - 84, height - 84), inner);
    // 四角小折线
    final corner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = theme.accent.withValues(alpha: .55);
    const inset = 58.0, arm = 18.0;
    for (final c in [
      const Offset(inset, inset),
      const Offset(width - inset, inset),
      const Offset(inset, height - inset),
      const Offset(width - inset, height - inset),
    ]) {
      final sx = c.dx < width / 2 ? 1.0 : -1.0;
      final sy = c.dy < height / 2 ? 1.0 : -1.0;
      canvas.drawLine(c, c + Offset(arm * sx, 0), corner);
      canvas.drawLine(c, c + Offset(0, arm * sy), corner);
    }
    // 中央藏书印
    const center = Offset(width / 2, height * .43);
    final sealOuter = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8
      ..color = theme.accent.withValues(alpha: .72);
    final sealInner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = .8
      ..color = theme.accent.withValues(alpha: .45);
    canvas.drawCircle(center, 46, sealOuter);
    canvas.drawCircle(center, 38, sealInner);
    final sealText = TextPainter(
      text: TextSpan(
          text: '藏',
          style: TextStyle(
              fontFamily: 'NotoSerifSC',
              fontSize: 38,
              color: theme.accent.withValues(alpha: .85),
              height: 1.0)),
      textDirection: TextDirection.ltr,
    )..layout();
    sealText.paint(canvas, center - Offset(sealText.width / 2, sealText.height / 2));
    sealText.dispose();
    final caption = TextPainter(
      text: TextSpan(
          text: '纸 间 藏 书',
          style: TextStyle(
              fontFamily: 'NotoSerifSC',
              fontSize: 15,
              letterSpacing: 2,
              color: ink.withValues(alpha: .42))),
      textDirection: TextDirection.ltr,
    )..layout();
    caption.paint(canvas, Offset((width - caption.width) / 2, center.dy + 68));
    caption.dispose();
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(width, height);
    } finally {
      picture.dispose();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    coverShader.dispose();
    titleShader.dispose();
    endpaperShader.dispose();
    cover.dispose();
    title.dispose();
    endpaper.dispose();
  }

  bool _disposed = false;
}

/// Projects the rigid boards and page block using a single camera. Textured
/// surfaces are tessellated to preserve perspective across the cover image.
///
/// 每帧的开销控制：
/// - 相机三角函数只在构造 [BookCamera] 时算一次；
/// - 贴图网格的索引与 UV 常驻在 [BookSceneTextures] 里，每帧只投影顶点；
/// - 投影阴影用几层错位半透明面片模拟，不再用昂贵的 `MaskFilter.blur`；
/// - 贴图在快速转动中用低滤波质量，避免浏览器里逐帧高质量重采样。
class BookSceneRenderer extends CustomPainter {
  const BookSceneRenderer(
      {required this.camera,
      required this.angle,
      required this.textures,
      this.theme = BookTheme.standard,
      this.geometry = const BookSceneGeometry()});
  final BookCamera camera;
  final double angle;
  final BookSceneTextures? textures;

  /// 当前阅读纸色：决定打开/合上时书页与舞台的明暗。
  final BookTheme theme;
  final BookSceneGeometry geometry;

  Path _path(List<BookPoint> points) =>
      Path()..addPolygon(points.map(camera.project).toList(), true);
  double _area(List<BookPoint> points) {
    final p = points.map(camera.project).toList();
    var sum = 0.0;
    for (var i = 0; i < p.length; i++) {
      final a = p[i], b = p[(i + 1) % p.length];
      sum += a.dx * b.dy - b.dx * a.dy;
    }
    return sum / 2;
  }

  void _texture(Canvas canvas, BookPoint Function(double, double) point,
      ui.ImageShader shader, List<Offset> uv, Paint paint) {
    final positions = <Offset>[];
    for (var y = 0; y <= BookSceneTextures.rows; y++) {
      final v = y / BookSceneTextures.rows;
      for (var x = 0; x <= BookSceneTextures.cols; x++) {
        positions.add(camera.project(point(x / BookSceneTextures.cols, v)));
      }
    }
    final vertices = ui.Vertices(ui.VertexMode.triangles, positions,
        textureCoordinates: uv, indices: BookSceneTextures.indices);
    canvas.drawVertices(vertices, BlendMode.src, paint..shader = shader);
    vertices.dispose();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = geometry.width / 2, d = geometry.thickness;
    final front = geometry.plane(0), back = geometry.plane(d);
    final cover = [
      geometry.coverPoint(0, 0, angle),
      geometry.coverPoint(1, 0, angle),
      geometry.coverPoint(1, 1, angle),
      geometry.coverPoint(0, 1, angle)
    ];
    final shadowBase = _path(back);
    // 书脊/封底侧面的颜色跟随书架上那本书的书脊主色。
    final sideColor = textures?.spineColor ?? const Color(0xFF74513B);

    // 软阴影：由内到外几层逐渐外扩、逐渐变淡的轮廓叠加。没有模糊滤镜，
    // 在 Web / 中端机上成本可以忽略。
    final shadowPaint = Paint();
    for (var i = 0; i < 4; i++) {
      final k = .45 + i * .38;
      final shift = Offset(camera.scale * .019 * k, camera.scale * .029 * k);
      shadowPaint.color = const Color(0xFF2C2015).withValues(alpha: .075 - i * .016);
      canvas.drawPath(shadowBase.shift(shift), shadowPaint);
    }

    // Sort surfaces by their camera-space depth. Back-facing surfaces are culled.
    final faces =
        <({List<BookPoint> points, Color color, bool edges, int kind})>[
      (
        points: back.reversed.toList(),
        color: sideColor,
        edges: false,
        kind: 0
      ),
      (
        points: [front[0], front[3], back[3], back[0]],
        color: sideColor,
        edges: false,
        kind: 0
      ),
      (
        points: [front[1], back[1], back[2], front[2]],
        color: theme.paperEdgeTint,
        edges: true,
        kind: 0
      ),
      (
        points: [front[0], back[0], back[1], front[1]],
        color: theme.paperBack,
        edges: true,
        kind: 0
      ),
      (
        points: [front[3], front[2], back[2], back[3]],
        color: theme.paperEdgeTint,
        edges: true,
        kind: 0
      ),
      (points: front, color: theme.paper, edges: false, kind: 1),
      (
        points: _area(cover) >= 0 ? cover : cover.reversed.toList(),
        color: theme.paperBack,
        edges: false,
        kind: _area(cover) >= 0 ? 2 : 3
      ),
    ];
    double depth(List<BookPoint> p) =>
        p.map((v) => camera.view(v).z).reduce((a, b) => a + b) / p.length;
    faces.sort((a, b) => depth(b.points).compareTo(depth(a.points)));

    final fill = Paint()..isAntiAlias = true;
    final edgePaint = Paint()
      ..color = theme.inkFaint.withValues(alpha: .32)
      ..strokeWidth = .55;
    final texturePaint = Paint()
      ..filterQuality = FilterQuality.low
      ..isAntiAlias = true;
    for (final face in faces) {
      if (_area(face.points) <= .01) continue;
      final path = _path(face.points);
      canvas.drawPath(path, fill..color = face.color);
      if (face.edges) {
        canvas.save();
        canvas.clipPath(path);
        for (var i = 1; i < 17; i++) {
          final t = i / 17;
          final a = face.points[0].lerp(face.points[3], t);
          final b = face.points[1].lerp(face.points[2], t);
          canvas.drawLine(camera.project(a), camera.project(b), edgePaint);
        }
        canvas.restore();
      }
      final tex = textures;
      if (face.kind == 1 && tex != null) {
        _texture(canvas, (u, v) => BookPoint(-w + 2 * w * u, v - .5, 0),
            tex.titleShader, tex.titleUv, texturePaint);
      } else if (face.kind == 2 && tex != null) {
        _texture(canvas, (u, v) => geometry.coverPoint(u, v, angle),
            tex.coverShader, tex.coverUv, texturePaint);
      } else if (face.kind == 3 && tex != null) {
        // 封壳翻过去之后朝上的是环衬。
        _texture(canvas, (u, v) => geometry.coverPoint(u, v, angle),
            tex.endpaperShader, tex.endpaperUv, texturePaint);
      }
      if (face.kind == 2 || face.kind == 3) {
        canvas.save();
        canvas.clipPath(path);
        final bounds = path.getBounds();
        if (!bounds.isEmpty) {
          canvas.drawRect(
              bounds,
              Paint()
                ..shader = ui.Gradient.linear(
                    bounds.topLeft, bounds.bottomRight, [
                  const Color(0x18FFFFFF),
                  const Color(0x00000000),
                  const Color(0x2227190E)
                ], const [
                  0,
                  .5,
                  1
                ]));
        }
        canvas.restore();
        canvas.drawPath(
            path,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = .8
              ..color = const Color(0x66715A40));
      }
    }

    // 书脊沟槽：封壳翻到左边、内页摊平之后，沿中缝给两页共用一道渐隐的
    // 暗影，左右两半才是同一本摊开的书，而不是两块并排的平板。
    // 只在整个书摊开的过程中出现；一个渐变四边形，零额外图层。
    final openK = ((angle - 1.85) / (2.55 - 1.85)).clamp(0.0, 1.0);
    if (openK > 0.01) {
      final k = openK * openK * (3 - 2 * openK);
      // 中缝在书脊处：书脊是页块的左边（x = -w），封壳翻过去后从 -w 向左展开。
      final spine = -w;
      Color shade(double a) => theme.shadowTint.withValues(alpha: a * k);
      const halfGutter = .10;
      canvas.drawPath(
          _path([
            BookPoint(spine - halfGutter, -.5, 0),
            BookPoint(spine + halfGutter, -.5, 0),
            BookPoint(spine + halfGutter, .5, 0),
            BookPoint(spine - halfGutter, .5, 0),
          ]),
          Paint()
            ..shader = ui.Gradient.linear(
                camera.project(BookPoint(spine - halfGutter, 0, 0)),
                camera.project(BookPoint(spine + halfGutter, 0, 0)),
                <Color>[
                  shade(0),
                  shade(.02),
                  shade(.055),
                  shade(.085),
                  shade(.055),
                  shade(.02),
                  shade(0),
                ],
                const [0.0, .14, .30, .5, .70, .86, 1.0]));
      // 中缝本身压一条极窄的暗线：像两页纸陷进装订线的那道缝。
      const halfSeam = .012;
      canvas.drawPath(
          _path([
            BookPoint(spine - halfSeam, -.5, 0),
            BookPoint(spine + halfSeam, -.5, 0),
            BookPoint(spine + halfSeam, .5, 0),
            BookPoint(spine - halfSeam, .5, 0),
          ]),
          Paint()
            ..shader = ui.Gradient.linear(
                camera.project(BookPoint(spine - halfSeam, 0, 0)),
                camera.project(BookPoint(spine + halfSeam, 0, 0)),
                <Color>[shade(0), shade(.10), shade(0)],
                const [0.0, .5, 1.0]));
    }
  }

  @override
  bool shouldRepaint(covariant BookSceneRenderer old) =>
      old.camera != camera ||
      old.angle != angle ||
      old.textures != textures ||
      old.theme != theme ||
      old.geometry != geometry;
}
