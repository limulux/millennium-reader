import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../models/book_data.dart';
import '../theme/book_theme.dart';
import '../theme/shelf_theme.dart';
import 'cover_design.dart';
import 'spine_painter.dart' show SpinePainter;

/// 封面的最终装饰层：书口纸页、精装书壳边、铰链压槽、布面肌理与随转角移动的反光。
///
/// 从书架抽取动画里独立出来，既被实时封面复用，也被离线烘焙
/// （[CoverBakeCache]）复用，保证两边的像素观感一致。
///
/// 它不读取书籍数据（书架实时调用只传 rotation/theme），所以对所有书用
/// 同一套「旧书封壳」处理：很窄的倒角亮线、细铰链槽、极淡的布纹和书角
/// 轻磨；对真封面只会压到边缘，不遮画面主体。
class CoverFinishPainter extends CustomPainter {
  const CoverFinishPainter({required this.rotation, required this.theme});
  final double rotation;
  final BookTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;
    final face = Rect.fromLTWH(0, 0, math.max(0, w - 4), math.max(0, h - 4));
    if (face.isEmpty) return;

    // 1) 书口：右侧 / 下侧的纸页断面 + 细页线（精装书壳比书芯大一圈）。
    final edge = Paint()..color = theme.paperBack;
    canvas.drawRect(Rect.fromLTWH(face.right, 2, 3, h - 4), edge);
    canvas.drawRect(Rect.fromLTWH(2, face.bottom, w - 3, 3), edge);
    final pageLine = Paint()
      ..color = theme.shadowTint.withValues(alpha: .22)
      ..strokeWidth = .5;
    for (var i = 1; i <= 4; i++) {
      final dx = face.right + i * .65;
      canvas.drawLine(Offset(dx, 3), Offset(dx, face.bottom), pageLine);
      final dy = face.bottom + i * .65;
      canvas.drawLine(Offset(3, dy), Offset(face.right, dy), pageLine);
    }
    // 纸页最外沿一条窄亮，托出书口厚度。
    canvas.drawLine(
      Offset(w - .8, 3),
      Offset(w - .8, h - 3),
      Paint()
        ..color = theme.highlightTint.withValues(alpha: .10)
        ..strokeWidth = .8,
    );

    canvas.save();
    canvas.clipRRect(
        RRect.fromRectAndRadius(face, const Radius.circular(2)));

    // 2) 极淡的布面织理：真封面上几乎看不见，只让整块封壳带一点纤维感；
    //    无封面封面的底纹更明显，两层叠起来也不脏。
    final pitch = math.max(2.4, face.height / 92);
    for (var y = pitch * .5, i = 0; y < face.height; y += pitch, i++) {
      canvas.drawLine(
        Offset(0, y),
        Offset(face.width, y),
        Paint()
          ..color = (i.isEven ? theme.highlightTint : theme.shadowTint)
              .withValues(alpha: i.isEven ? .014 : .018)
          ..strokeWidth = math.max(.4, pitch * .30),
      );
    }

    // 3) 铰链槽：左侧窄窄一条压暗 + 一道细高光，收在封面画框之外。
    final hingeW = face.width * .068;
    final hinge = Rect.fromLTWH(0, 0, hingeW, face.height);
    canvas.drawRect(
        hinge,
        Paint()
          ..shader = LinearGradient(
            colors: [
              theme.shadowTint.withValues(alpha: .34),
              theme.shadowTint.withValues(alpha: .15),
              theme.shadowTint.withValues(alpha: .22),
              theme.highlightTint.withValues(alpha: .075),
              theme.shadowTint.withValues(alpha: .10),
              theme.shadowTint.withValues(alpha: 0),
            ],
            stops: const [0, .22, .42, .58, .74, 1],
          ).createShader(hinge));
    final grooveX = face.width * .038;
    final grooveW = math.max(.6, face.width * .004);
    canvas.drawLine(
      Offset(grooveX, 1),
      Offset(grooveX, face.height - 1),
      Paint()
        ..color = theme.shadowTint.withValues(alpha: .24)
        ..strokeWidth = grooveW,
    );
    canvas.drawLine(
      Offset(grooveX + grooveW + .6, 1),
      Offset(grooveX + grooveW + .6, face.height - 1),
      Paint()
        ..color = theme.highlightTint.withValues(alpha: .075)
        ..strokeWidth = .7,
    );

    // 4) 随抽出转角移动的反光（保持克制，不洗白画面）。
    final shineW = face.width * .48;
    final shine = Rect.fromLTWH(
      face.width * (rotation * .85 - .38),
      0,
      shineW,
      face.height,
    );
    canvas.drawRect(
        shine,
        Paint()
          ..shader = LinearGradient(
            colors: [
              theme.highlightTint.withValues(alpha: 0),
              theme.highlightTint.withValues(alpha: .075 * (1 - rotation * .5)),
              theme.highlightTint.withValues(alpha: 0),
            ],
          ).createShader(shine));

    // 5) 封壳倒角：上/左窄亮线，下/右内侧压暗，像硬壳折进去的一圈。
    final hW = math.max(.8, face.width * .004);
    final topStrip = Rect.fromLTWH(0, 0, face.width, hW);
    canvas.drawRect(
      topStrip,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            theme.highlightTint.withValues(alpha: .14),
            theme.highlightTint.withValues(alpha: .03),
          ],
        ).createShader(topStrip),
    );
    final leftStrip = Rect.fromLTWH(0, 0, hW, face.height);
    canvas.drawRect(
      leftStrip,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            theme.highlightTint.withValues(alpha: .10),
            theme.highlightTint.withValues(alpha: .03),
          ],
        ).createShader(leftStrip),
    );
    final bottomShade = face.height * .02;
    final bottomStrip =
        Rect.fromLTWH(0, face.bottom - bottomShade, face.width, bottomShade);
    canvas.drawRect(
      bottomStrip,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            theme.shadowTint.withValues(alpha: 0),
            theme.shadowTint.withValues(alpha: .24),
          ],
        ).createShader(bottomStrip),
    );
    final rightShade = face.width * .018;
    final rightStrip =
        Rect.fromLTWH(face.right - rightShade, 0, rightShade, face.height);
    canvas.drawRect(
      rightStrip,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            theme.shadowTint.withValues(alpha: 0),
            theme.shadowTint.withValues(alpha: .22),
          ],
        ).createShader(rightStrip),
    );

    // 6) 书角轻微磨损：四角各一小段斜向擦亮 + 一道几乎看不见的压痕。
    final wearLight = Paint()
      ..color = theme.highlightTint.withValues(alpha: .085)
      ..strokeWidth = .8;
    final wearDark = Paint()
      ..color = theme.shadowTint.withValues(alpha: .10)
      ..strokeWidth = 1.0;
    final corner = math.max(3.0, face.width * .03);
    canvas.drawLine(Offset(1.4, corner), Offset(corner, 1.4), wearLight);
    canvas.drawLine(Offset(1.4, corner + 1), Offset(corner, 1.4), wearDark);
    canvas.drawLine(Offset(face.right - corner, 1.4),
        Offset(face.right - 1.4, corner), wearLight);
    canvas.drawLine(Offset(1.4, face.bottom - corner),
        Offset(corner, face.bottom - 1.4), wearLight);
    canvas.drawLine(Offset(face.right - corner, face.bottom - 1.4),
        Offset(face.right - 1.4, face.bottom - corner), wearLight);

    // 7) 内沿细描边（压住画面边缘，别让封面图“浮”在壳上）。
    canvas.drawRRect(
        RRect.fromRectAndRadius(face.deflate(.7), const Radius.circular(2)),
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1
          ..color = theme.highlightTint.withValues(alpha: .13));
    canvas.restore();

    // 8) 硬壳外沿：一道细暗线收边。
    canvas.drawRRect(
      RRect.fromRectAndRadius(face.deflate(.35), const Radius.circular(2.4)),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .7
        ..color = theme.shadowTint.withValues(alpha: .42),
    );
  }

  @override
  bool shouldRepaint(covariant CoverFinishPainter old) =>
      old.rotation != rotation || old.theme != theme;
}

/// 封面离线烘焙缓存。
///
/// 为什么需要：封面子树（圆角裁切 + 布面阴影 + 折痕渐变 + 描边 + 文字）
/// 在浏览器第一次转动着画出来时，CanvasKit 会现场编译二十来个 WebGL
/// 程序（实测约 160ms 卡顿，正好卡在书被抽出的瞬间）。把整张封面预先
/// 画成一张 `ui.Image`，抽书时只画一张贴图：既没有额外的绘制程序，
/// 也把每本书的封面子树从常驻 Widget 树里拿掉。
class CoverBakeCache {
  CoverBakeCache._();

  static final Map<String, ui.Image> _images = <String, ui.Image>{};
  static final Map<String, ui.Image> _decodedCovers = <String, ui.Image>{};
  static final Set<String> _pending = <String>{};
  /// 缓存已满时被放弃的 key：不再反复排队烘焙。
  ///
  /// 书多（超过 [_maxBaked]）或视口尺寸变化（宽高进了 key）时，缓存会满。
  /// 旧逻辑在「缓存满」后每本书的每次 build 都会重新排队、重新录制一遍
  /// 封面再丢弃（`_images.length < _maxBaked` 不成立）；现在记住这些 key，
  /// 直接走实时绘制兜底，不再空转 CPU。
  static final Set<String> _skipped = <String>{};
  static Future<void> _tail = Future<void>.value();
  static int _ok = 0;
  static String? lastError;

  /// 烘焙完成通知：封面控件监听它，拿到图后切换成贴图绘制。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static const int _maxBaked = 72;

  /// 解码后的原图缓存条数上限。一张目标宽度 ≤720 的封面解码后约 2–3MB，
  /// 旧实现只增不减（烘焙缓存有 72 条上限，这里没有），换尺寸/换书会一直
  /// 累积。超出时淘汰最早的一张并释放（烘焙队列是串行的，不存在在途使用）。
  static const int _maxDecodedCovers = 24;

  /// flutter test 的绑定类名里带 Test：默认不排烘焙队列（避免残留定时器），
  /// 需要专门验证烘焙时可把 [enabledInTests] 置 true。
  static bool enabledInTests = false;
  static bool get _isTestBinding =>
      WidgetsBinding.instance.runtimeType.toString().contains('Test');

  static final Map<String, ui.Image> _spines = <String, ui.Image>{};
  static final Set<String> _spinePending = <String>{};
  static int _okSpines = 0;

  /// 调试：已成功烘焙张数 / 最近一次失败原因。
  static int get bakedCount => _ok;
  static int get bakedSpineCount => _okSpines;
  static int get pendingCount => _pending.length;

  static String _key(
      BookData book, double width, double height, BookTheme theme, double pr) {
    final w = width.round();
    final h = height.round();
    final dpr = (pr * 10).round();
    return '${book.id}|${w}x$h@$dpr|${theme.paper.toARGB32()}'
        '|${theme.highlightTint.toARGB32()}|${theme.shadowTint.toARGB32()}'
        '|${theme.paperBack.toARGB32()}|${book.title.hashCode}'
        '|${book.author.hashCode}|${book.coverBytes?.length ?? 0}'
        '|${identityHashCode(book.coverBytes)}'
        // 模板/材质/框饰改动后旧贴图必须失效；book.id 已在 key 里，
        // 按 id 稳定选择的封皮款式随之变化。
        '|cv${CoverDesign.version}';
  }

  /// 同步取已烘焙好的封面（没有则返回 null）。
  static ui.Image? peek({
    required BookData book,
    required double width,
    required double height,
    required BookTheme theme,
    double pixelRatio = 2,
  }) =>
      _images[_key(book, width, height, theme, pixelRatio)];

  /// 排队烘焙（幂等）。按队列串行、每张之间让出一小段时间，
  /// 避免多本书同时烘焙把主线程占满。
  static void ensure({
    required BookData book,
    required double width,
    required double height,
    required BookTheme theme,
    double pixelRatio = 2,
  }) {
    if (width <= 0 || height <= 0) return;
    if (_isTestBinding && !enabledInTests) return;
    final key = _key(book, width, height, theme, pixelRatio);
    if (_images.containsKey(key) ||
        _skipped.contains(key) ||
        !_pending.add(key)) {
      return;
    }
    if (_images.length >= _maxBaked) {
      // 缓存已满且不会再淘汰：这张以后直接实时绘制，别再排一次无用烘焙。
      _pending.remove(key);
      _skipped.add(key);
      return;
    }
    _tail = _tail.then((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      try {
        final image = await _render(book, width, height, theme, pixelRatio);
        if (_images.length < _maxBaked) {
          _images[key] = image;
          revision.value++;
          _ok++;
        } else {
          image.dispose();
          _skipped.add(key);
        }
      } catch (e) {
        lastError = '$e';
        debugPrint('封面烘焙失败 ${book.title}: $e');
      } finally {
        _pending.remove(key);
      }
    });
  }

  /// 书脊烘焙：抽书时书脊跟着做透视旋转，若还让 [SpinePainter] 现场画
  /// （布纹乘色 + 渐变 + 文字），Skia 在透视变换下会另编一批程序；
  /// 预先画成一张贴图后，旋转期间只剩贴图顶点取样。
  static String _spineKey(BookData book, double width, double height,
          BookTheme theme, ShelfTheme shelf, int seed, double pr) =>
      'sp|${book.id}|${width.round()}x${height.round()}@${(pr * 10).round()}'
      '|$seed|${theme.paper.toARGB32()}|${theme.highlightTint.toARGB32()}'
      '|${theme.shadowTint.toARGB32()}|${shelf.woodBase.toARGB32()}'
      '|${book.title.hashCode}|${book.isLastOpened}';

  static ui.Image? peekSpine({
    required BookData book,
    required double width,
    required double height,
    required BookTheme theme,
    required ShelfTheme shelfTheme,
    required int seed,
    double pixelRatio = 2,
  }) =>
      _spines[_spineKey(book, width, height, theme, shelfTheme, seed, pixelRatio)];

  static void ensureSpine({
    required BookData book,
    required double width,
    required double height,
    required BookTheme theme,
    required ShelfTheme shelfTheme,
    required int seed,
    double pixelRatio = 2,
  }) {
    if (width <= 0 || height <= 0) return;
    if (_isTestBinding && !enabledInTests) return;
    final key = _spineKey(book, width, height, theme, shelfTheme, seed, pixelRatio);
    if (_spines.containsKey(key) || !_spinePending.add(key)) return;
    _tail = _tail.then((_) async {
      await Future<void>.delayed(const Duration(milliseconds: 32));
      try {
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width, height));
        canvas.scale(pixelRatio);
        SpinePainter(
          book: book,
          theme: theme,
          shelfTheme: shelfTheme,
          seed: seed,
        ).paint(canvas, Size(width, height));
        final picture = recorder.endRecording();
        final image = await picture.toImage(
            (width * pixelRatio).ceil(), (height * pixelRatio).ceil());
        picture.dispose();
        if (_spines.length < _maxBaked) {
          _spines[key] = image;
          _okSpines++;
          revision.value++;
        } else {
          image.dispose();
        }
      } catch (e) {
        lastError = 'spine: $e';
        debugPrint('书脊烘焙失败 ${book.title}: $e');
      } finally {
        _spinePending.remove(key);
      }
    });
  }

  static Future<ui.Image> _render(
    BookData book,
    double width,
    double height,
    BookTheme theme,
    double pr,
  ) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder, Rect.fromLTWH(0, 0, width, height));
    canvas.scale(pr);
    final face = Rect.fromLTWH(0, 0, width - 4, height - 4);

    ui.Image? decoded;
    if (book.coverBytes != null) {
      final targetWidth = (width * pr).ceil().clamp(240, 720);
      decoded = await _decodeCover(book, targetWidth);
    }

    canvas.save();
    canvas.clipRRect(
        RRect.fromRectAndRadius(face, const Radius.circular(2)));
    if (decoded != null) {
      _drawCoverFit(canvas, face, decoded);
      // 真封面之外压一圈精装书壳边（与 DemoCover 的实时叠层同源）。
      CoverDesign.paintCaseEdge(canvas, face, book.id);
    } else {
      _paintGenerated(canvas, face, book, theme);
    }
    canvas.restore();

    // 与实时封面同一套封壳装饰（取抽出一半时的反光角度作静态底）。
    CoverFinishPainter(rotation: .85, theme: theme)
        .paint(canvas, Size(width, height));

    final picture = recorder.endRecording();
    try {
      return await picture.toImage(
          (width * pr).ceil(), (height * pr).ceil());
    } finally {
      picture.dispose();
    }
  }

  /// 程序化封面：与 DemoCover / CoverGenerator / 3D 兜底封面共用
  /// [CoverDesign.paintDefault]，不再各自维护一套排版。
  static void _paintGenerated(
      Canvas canvas, Rect face, BookData book, BookTheme theme) {
    CoverDesign.paintDefault(
      canvas,
      face,
      title: book.title,
      author: book.author,
      seed: book.id,
      fontFamily: theme.fontFamily,
    );
  }

  static Future<ui.Image?> _decodeCover(BookData book, int targetWidth) async {
    final bytes = book.coverBytes;
    if (bytes == null) return null;
    final key =
        '${book.id}|${identityHashCode(bytes)}|${bytes.length}|$targetWidth';
    final cached = _decodedCovers[key];
    if (cached != null) return cached;
    try {
      final codec =
          await ui.instantiateImageCodec(bytes, targetWidth: targetWidth);
      final frame = await codec.getNextFrame();
      codec.dispose();
      _decodedCovers[key] = frame.image;
      while (_decodedCovers.length > _maxDecodedCovers) {
        final oldest = _decodedCovers.keys.first;
        _decodedCovers.remove(oldest)?.dispose();
      }
      return frame.image;
    } catch (e) {
      debugPrint('封面解码失败 ${book.title}: $e');
      return null;
    }
  }

  static void _drawCoverFit(Canvas canvas, Rect dst, ui.Image image) {
    final iw = image.width.toDouble(), ih = image.height.toDouble();
    if (iw <= 0 || ih <= 0) return;
    final scale = math.max(dst.width / iw, dst.height / ih);
    final sw = dst.width / scale, sh = dst.height / scale;
    final src = Rect.fromLTWH((iw - sw) / 2, (ih - sh) / 2, sw, sh);
    canvas.drawImageRect(
      image,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.medium,
    );
  }
}
