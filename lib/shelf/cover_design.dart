import 'dart:math' as math;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

import '../randomness/seeded_rng.dart';
import '../theme/book_theme.dart';

/// 无封面书的封皮材质款式。
///
/// 三款共用同一底色、同一金线框、同一版式与同一枚藏书印 —— 它们是
/// 「同一款统一封面」的三种布面手感，只改变底纹的织法，不改变系列观感。
/// 具体款式按 [CoverDesign.finishForSeed] 由书 id 稳定选出。
enum CoverFinishKind {
  /// 布面精装：细密的经纬织纹。
  cloth,

  /// 皮面烫金：细微的皮纹颗粒与浅折痕。
  leather,

  /// 纸面素笺：短纤维与细小斑点。
  paper,
}

/// 统一封面的排版结果。
///
/// 绘制与测试共用同一份版式：标题自动缩字号/换行，作者单行省略，
/// 所有元素都落在双金线框内，并且标题、作者不会压到下方的藏书印。
@immutable
class CoverTextLayout {
  const CoverTextLayout({
    required this.size,
    required this.compact,
    required this.frameOuter,
    required this.frameInner,
    required this.emblemY,
    required this.emblemR,
    required this.titlePainter,
    required this.titleRect,
    required this.authorPainter,
    required this.authorRect,
    required this.ruleY,
    required this.ruleHalfWidth,
    required this.ruleRadius,
    required this.sealRect,
  });

  final Size size;

  /// 小缩略图（续读卡 50×70 等）走紧凑版式：去掉徽饰/印文，字号重新配比。
  final bool compact;

  final Rect frameOuter;
  final Rect frameInner;

  final double emblemY;
  final double emblemR;

  final TextPainter titlePainter;
  final Rect titleRect;

  /// 作者为空时为 null。
  final TextPainter? authorPainter;
  final Rect authorRect;

  final double ruleY;
  final double ruleHalfWidth;
  final double ruleRadius;

  final Rect sealRect;

  double get titleFontSize => titlePainter.text!.style!.fontSize!;
  double get authorFontSize => authorPainter?.text?.style?.fontSize ?? 0;
}

/// 封面美术的统一来源：无封面书共用的一款「墨绿书布 + 双金线 + 藏书印」封面，
/// 以及有图封面的精装书壳边。
///
/// 书架静态烘焙（`CoverBakeCache`）、实时封面（`DemoCover`）、续读卡缩略图
/// （`ReadingDeck`）、原生导入生成封面（`CoverGenerator`）与 3D 开书封面
/// （`BookSceneRenderer` 的兜底封面）全部调用这里的同一套绘制，
/// 保证同一种书在任何位置看起来都是同一张封面。
///
/// 只做矢量绘制（路径/线/文字），不依赖贴图加载，因此三端（VM / Web / 测试）
/// 观感一致，也不会引入额外异步状态。
class CoverDesign {
  CoverDesign._();

  /// 模板版本：改动底纹、框饰或版式时递增，让 [CoverBakeCache] 的旧贴图失效。
  static const int version = 3;

  // —— 统一封面的固定配色（不随阅读主题变化，所有无封面书同款）——
  static const Color clothBase = Color(0xFF2F4A3B);
  static const Color clothLight = Color(0xFF3C5B49);
  static const Color clothDeep = Color(0xFF17261E);
  static const Color gold = Color(0xFFC9A86A);
  static const Color goldLight = Color(0xFFE8D3A3);
  static const Color goldDeep = Color(0xFF8D7342);
  static const Color ivory = Color(0xFFF2E8CE);
  static const Color sealRed = Color(0xFFA8402C);
  static const Color sealDeep = Color(0xFF7E2C1E);

  /// 藏书印印文：2×2 排（纸间 / 藏书）。
  static const String sealText = '纸间藏书';

  /// 有图封面的精装书壳边（按款式取色，都压得很暗，只做收边不抢画面）。
  static const Color caseCloth = Color(0xFF2A3E33);
  static const Color caseLeather = Color(0xFF34261C);
  static const Color casePaper = Color(0xFF41352A);

  /// 按书 id 稳定选款式（与书脊的系列色无关，同一本书永远同一款）。
  static CoverFinishKind finishForSeed(int seed) =>
      CoverFinishKind.values[seed.abs() % CoverFinishKind.values.length];

  static Color caseColor(CoverFinishKind kind) => switch (kind) {
        CoverFinishKind.cloth => caseCloth,
        CoverFinishKind.leather => caseLeather,
        CoverFinishKind.paper => casePaper,
      };

  // ---------------------------------------------------------------------------
  // 版式
  // ---------------------------------------------------------------------------

  /// 计算统一封面的版式。纯函数，不触碰画布，便于测试与复用。
  static CoverTextLayout layoutFor({
    required Size size,
    required String title,
    required String author,
    String fontFamily = 'NotoSerifSC',
    List<String> fontFamilyFallback = BookTheme.serifFallback,
  }) {
    final w = size.width;
    final h = size.height;
    final compact = w < 96;
    final cx = w / 2;

    final insetX = w * (compact ? .075 : .078);
    final insetY = w * (compact ? .080 : .085);
    final frameOuter =
        Rect.fromLTWH(insetX, insetY, w - insetX * 2, h - insetY * 2);
    final frameInner = frameOuter.deflate(w * (compact ? .030 : .036));

    final emblemY = h * (compact ? .125 : .152);
    final emblemR = w * (compact ? .022 : .040);

    final sealSide = w * (compact ? .15 : .16);
    final sealCenterY = h * (compact ? .840 : .845);
    final sealRect = Rect.fromCenter(
      center: Offset(cx, sealCenterY),
      width: sealSide,
      height: sealSide,
    );

    // 标题：固定顶线，字号从大到小试到能完整放下（最多 4 行）。
    final maxTextW = w * .70;
    final titleTop = h * (compact ? .215 : .285);
    final baseTitleMaxH = h * (compact ? .37 : .34);
    final maxTitleSize = w * (compact ? .19 : .18);
    final minTitleSize =
        compact ? math.max(4.8, w * .095) : math.max(6.5, w * .052);
    final sizeStep = math.max(compact ? .25 : .5, w * .005);
    final ruleRadius = w * (compact ? .010 : .012);
    final ruleGap = h * .028;

    final displayTitle = title.trim().isEmpty ? '未命名' : title.trim();

    // 作者：单行，超出省略。先把作者行高预留出来，标题只能用到「分隔饰 +
    // 作者 + 藏书印」之前，避免把作者挤到印上（极小尺寸才允许让掉作者）。
    final authorSize =
        compact ? math.max(5.0, w * .10) : math.max(9.0, w * .058);
    final displayAuthor = author.trim();
    final authorHeight = displayAuthor.isEmpty ? 0.0 : authorSize * 1.25;
    final roomForTitle = sealRect.top -
        h * .018 -
        titleTop -
        ruleGap * 2 -
        ruleRadius * 2 -
        authorHeight;
    final titleMaxH = math.min(
      baseTitleMaxH,
      math.max(minTitleSize * 1.28, roomForTitle),
    );

    TextPainter measureTitle(double fontSize) {
      final tp = TextPainter(
        text: TextSpan(
          text: displayTitle,
          style: TextStyle(
            color: ivory,
            fontSize: fontSize,
            height: 1.28,
            letterSpacing: fontSize * .035,
            fontFamily: fontFamily,
            fontFamilyFallback: fontFamilyFallback,
            fontWeight: FontWeight.w600,
            shadows: <Shadow>[
              Shadow(
                color: clothDeep.withValues(alpha: .58),
                offset: Offset(0, fontSize * .075),
                blurRadius: fontSize * .07,
              ),
            ],
          ),
        ),
        textAlign: TextAlign.center,
        maxLines: 4,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: maxTextW);
      return tp;
    }

    var fontSize = maxTitleSize;
    var titlePainter = measureTitle(fontSize);
    while (fontSize > minTitleSize) {
      final fits =
          !titlePainter.didExceedMaxLines && titlePainter.height <= titleMaxH;
      if (fits) break;
      final next = math.max(minTitleSize, fontSize - sizeStep);
      if (next == fontSize) break;
      fontSize = next;
      titlePainter.dispose();
      titlePainter = measureTitle(fontSize);
    }
    final titleRect = Rect.fromLTWH(
      (w - titlePainter.width) / 2,
      titleTop,
      titlePainter.width,
      titlePainter.height,
    );

    // 分隔饰（短线 + 菱形）。
    final ruleY = titleTop + titlePainter.height + ruleGap + ruleRadius;

    // 作者：单行，超出省略。
    TextPainter? authorPainter;
    final authorTop = ruleY + ruleRadius + ruleGap;
    if (displayAuthor.isNotEmpty) {
      authorPainter = TextPainter(
        text: TextSpan(
          text: displayAuthor,
          style: TextStyle(
            color: ivory.withValues(alpha: .82),
            fontSize: authorSize,
            height: 1.25,
            letterSpacing: authorSize * (compact ? .06 : .16),
            fontFamily: fontFamily,
            fontFamilyFallback: fontFamilyFallback,
            shadows: <Shadow>[
              Shadow(
                color: clothDeep.withValues(alpha: .48),
                offset: Offset(0, authorSize * .07),
                blurRadius: authorSize * .06,
              ),
            ],
          ),
        ),
        textAlign: TextAlign.center,
        maxLines: 1,
        ellipsis: '…',
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: w * .72);
    }
    var authorRect = authorPainter == null
        ? Rect.fromLTWH(cx, authorTop, 0, 0)
        : Rect.fromLTWH(
            (w - authorPainter.width) / 2,
            authorTop,
            authorPainter.width,
            authorPainter.height,
          );
    // 极小尺寸（如整理面板里的 42×58 缩略封面）遇到很长书名时，作者行会
    // 顶到藏书印：宁可把作者让掉，也不让两行叠在一起。
    if (authorPainter != null &&
        authorRect.bottom > sealRect.top - h * .012) {
      authorPainter.dispose();
      authorPainter = null;
      authorRect = Rect.fromLTWH(cx, authorTop, 0, 0);
    }

    return CoverTextLayout(
      size: size,
      compact: compact,
      frameOuter: frameOuter,
      frameInner: frameInner,
      emblemY: emblemY,
      emblemR: emblemR,
      titlePainter: titlePainter,
      titleRect: titleRect,
      authorPainter: authorPainter,
      authorRect: authorRect,
      ruleY: ruleY,
      ruleHalfWidth: w * .17,
      ruleRadius: ruleRadius,
      sealRect: sealRect,
    );
  }

  // ---------------------------------------------------------------------------
  // 绘制
  // ---------------------------------------------------------------------------

  /// 无封面书的统一封面。`rect` 就是封面画面区（不含书口纸页）。
  static void paintDefault(
    Canvas canvas,
    Rect rect, {
    required String title,
    required String author,
    required int seed,
    String fontFamily = 'NotoSerifSC',
    List<String> fontFamilyFallback = BookTheme.serifFallback,
  }) {
    final w = rect.width;
    final h = rect.height;
    if (w <= 0 || h <= 0) return;
    final size = Size(w, h);
    final kind = finishForSeed(seed);
    final l = layoutFor(
      size: size,
      title: title,
      author: author,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );

    canvas.save();
    canvas.translate(rect.left, rect.top);
    final full = Offset.zero & size;

    // 1) 墨绿书布底色：上左微微受光，右下压深。
    canvas.drawRect(
      full,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[clothLight, clothBase, Color(0xFF22382C)],
          stops: <double>[0, .46, 1],
        ).createShader(full),
    );

    // 2) 封皮材质（布纹 / 皮纹 / 纸纤维）。
    _paintGrain(canvas, size, kind, seed);

    // 3) 受光与暗角：暖光落在左上，四角轻压暗，让平涂有厚度。
    canvas.drawRect(
      full,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.38, -.62),
          radius: 1.28,
          colors: <Color>[
            goldLight.withValues(alpha: .10),
            const Color(0x00000000),
            clothDeep.withValues(alpha: .44),
          ],
          stops: const <double>[0, .48, 1],
        ).createShader(full),
    );

    // 4) 双金线框 + 角饰。
    _paintFrame(canvas, l);

    // 5) 顶部小徽饰。
    _paintEmblem(canvas, l);

    // 6) 标题（宋体，自动缩字号/换行；暗影已写进 TextStyle.shadows）。
    l.titlePainter.paint(canvas, l.titleRect.topLeft);

    // 7) 标题下的短分隔线 + 菱形。
    _paintRule(canvas, l);

    // 8) 作者。
    final authorPainter = l.authorPainter;
    if (authorPainter != null) {
      authorPainter.paint(canvas, l.authorRect.topLeft);
    }

    // 9) 底部「纸间藏书」小印 + 两侧短饰线。
    _paintSeal(canvas, l);

    canvas.restore();
  }

  static void _paintFrame(Canvas canvas, CoverTextLayout l) {
    final w = l.size.width;
    final compact = l.compact;
    final outerStroke = compact ? 1.0 : math.max(1.3, w * .0105);
    final innerStroke = compact ? .55 : math.max(.7, w * .0038);

    canvas.drawRect(
      l.frameOuter,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = outerStroke
        ..color = gold.withValues(alpha: .80),
    );
    canvas.drawRect(
      l.frameInner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = innerStroke
        ..color = gold.withValues(alpha: .50),
    );

    // 四角小菱形（压在外框角上，像书壳的角件）。
    final cr = w * (compact ? .016 : .018);
    for (final c in <Offset>[
      l.frameOuter.topLeft,
      l.frameOuter.topRight,
      l.frameOuter.bottomLeft,
      l.frameOuter.bottomRight,
    ]) {
      canvas.drawPath(
        _diamond(c, cr),
        Paint()..color = gold.withValues(alpha: .92),
      );
      if (!compact) {
        canvas.drawCircle(
          c,
          cr * .30,
          Paint()..color = clothDeep.withValues(alpha: .85),
        );
      }
    }

    // 内框四角的小点，收住角线。
    if (!compact) {
      final dot = Paint()..color = gold.withValues(alpha: .55);
      for (final c in <Offset>[
        l.frameInner.topLeft,
        l.frameInner.topRight,
        l.frameInner.bottomLeft,
        l.frameInner.bottomRight,
      ]) {
        canvas.drawCircle(c, math.max(.7, w * .0042), dot);
      }
    }
  }

  static void _paintEmblem(Canvas canvas, CoverTextLayout l) {
    final w = l.size.width;
    final cx = w / 2;
    final cy = l.emblemY;
    final r = l.emblemR;
    if (l.compact) {
      canvas.drawPath(
        _diamond(Offset(cx, cy), r),
        Paint()..color = gold.withValues(alpha: .85),
      );
      return;
    }
    canvas.drawCircle(
      Offset(cx, cy),
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(.8, w * .0044)
        ..color = gold.withValues(alpha: .72),
    );
    canvas.drawPath(
      _diamond(Offset(cx, cy), r * .44),
      Paint()..color = gold.withValues(alpha: .92),
    );
    // 圆徽两侧的短饰线。
    final linePaint = Paint()
      ..color = gold.withValues(alpha: .42)
      ..strokeWidth = math.max(.7, w * .0036);
    final endDot = Paint()..color = gold.withValues(alpha: .66);
    for (final s in <double>[-1, 1]) {
      final start = cx + s * (r + w * .020);
      final end = start + s * w * .070;
      canvas.drawLine(Offset(start, cy), Offset(end, cy), linePaint);
      canvas.drawPath(
        _diamond(Offset(end + s * w * .007, cy), w * .0065),
        endDot,
      );
    }
  }

  static void _paintRule(Canvas canvas, CoverTextLayout l) {
    final w = l.size.width;
    final cx = w / 2;
    final y = l.ruleY;
    final half = l.ruleHalfWidth;
    final r = l.ruleRadius;
    final linePaint = Paint()
      ..color = gold.withValues(alpha: .52)
      ..strokeWidth = math.max(.6, w * .0038);
    final gap = r + w * .012;
    canvas.drawLine(Offset(cx - half, y), Offset(cx - gap, y), linePaint);
    canvas.drawLine(Offset(cx + gap, y), Offset(cx + half, y), linePaint);
    canvas.drawPath(
      _diamond(Offset(cx, y), r),
      Paint()..color = gold.withValues(alpha: .86),
    );
    if (!l.compact) {
      final dot = Paint()..color = gold.withValues(alpha: .55);
      canvas.drawCircle(Offset(cx - half, y), r * .34, dot);
      canvas.drawCircle(Offset(cx + half, y), r * .34, dot);
    }
  }

  static void _paintSeal(Canvas canvas, CoverTextLayout l) {
    final w = l.size.width;
    final sr = l.sealRect;
    final cx = w / 2;
    final rr = RRect.fromRectAndRadius(sr, Radius.circular(sr.width * .14));

    canvas.drawRRect(
      rr,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[sealRed, sealDeep],
        ).createShader(sr),
    );
    canvas.drawRRect(
      rr.deflate(sr.width * .075),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(.6, sr.width * .045)
        ..color = ivory.withValues(alpha: .55),
    );

    if (l.compact) {
      // 缩略图上字太小会糊成一团：只留一点印泥的亮色示意。
      canvas.drawCircle(
        sr.center,
        sr.width * .13,
        Paint()..color = ivory.withValues(alpha: .62),
      );
      return;
    }

    final fs = sr.width * .32;
    final style = TextStyle(
      color: ivory.withValues(alpha: .92),
      fontSize: fs,
      height: 1.0,
      fontWeight: FontWeight.w600,
      fontFamily: 'NotoSerifSC',
      fontFamilyFallback: BookTheme.serifFallback,
      letterSpacing: fs * .05,
    );
    // 2×2 印文：上「纸间」、下「藏书」。
    const rows = <String>['纸间', '藏书'];
    for (var i = 0; i < rows.length; i++) {
      final tp = TextPainter(
        text: TextSpan(text: rows[i], style: style),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(
        canvas,
        Offset(
          cx - tp.width / 2,
          sr.center.dy +
              (i == 0 ? -1 : 1) * sr.height * .205 -
              tp.height / 2,
        ),
      );
      tp.dispose();
    }

    // 印章两侧的短金线，让底部不至于只剩一枚红印。
    final y = sr.center.dy;
    final linePaint = Paint()
      ..color = gold.withValues(alpha: .34)
      ..strokeWidth = math.max(.6, w * .0032);
    final endDot = Paint()..color = gold.withValues(alpha: .52);
    for (final s in <double>[-1, 1]) {
      final inner = cx + s * (sr.width / 2 + w * .022);
      final outer = inner + s * w * .085;
      canvas.drawLine(Offset(inner, y), Offset(outer, y), linePaint);
      canvas.drawPath(
        _diamond(Offset(outer + s * w * .006, y), w * .006),
        endDot,
      );
    }
  }

  /// 封皮材质底纹。全部用线/小椭圆，不用 blur，烘焙与动画期间都便宜。
  static void _paintGrain(
    Canvas canvas,
    Size size,
    CoverFinishKind kind,
    int seed,
  ) {
    final w = size.width;
    final h = size.height;
    final rng = SeededRng(seed ^ 0x51F15E);
    const light = goldLight;
    const dark = clothDeep;

    canvas.save();
    canvas.clipRect(Offset.zero & size);
    switch (kind) {
      case CoverFinishKind.cloth:
        // 横向纬线：明暗相间，轻微起伏，像手工织布。
        final pitch = math.max(2.0, w * .0135);
        var i = 0;
        for (var y = pitch * .6; y < h; y += pitch, i++) {
          canvas.drawLine(
            Offset(0, y),
            Offset(w, y + rng.signed(i + 900) * pitch * .18),
            Paint()
              ..color = (i.isEven ? light : dark)
                  .withValues(alpha: (i.isEven ? .028 : .036) + rng.unit(i) * .010)
              ..strokeWidth = math.max(.45, pitch * .34),
          );
        }
        // 纵向经线，疏一些，只做交织感。
        final vp = pitch * 2.5;
        i = 0;
        for (var x = vp * .5; x < w; x += vp, i++) {
          canvas.drawLine(
            Offset(x + rng.signed(i + 700) * vp * .18, 0),
            Offset(x, h),
            Paint()
              ..color = (i.isEven ? light : dark)
                  .withValues(alpha: .014 + rng.unit(i + 500) * .010)
              ..strokeWidth = math.max(.45, pitch * .30),
          );
        }
        break;
      case CoverFinishKind.leather:
        // 皮面：细小的颗粒与几道浅折痕，避免镜面塑料感。
        final n = (w * h / 240).round().clamp(24, 240);
        for (var i = 0; i < n; i++) {
          final dx = rng.unit(i * 3 + 1) * w;
          final dy = rng.unit(i * 3 + 2) * h;
          final r = math.max(.6, w * .011 * (.35 + rng.unit(i * 3 + 3) * .9));
          final isLight = i.isEven;
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(dx, dy),
              width: r * 2.2,
              height: r * 1.5,
            ),
            Paint()
              ..color = (isLight ? light : dark)
                  .withValues(alpha: isLight ? .032 : .060),
          );
        }
        for (var i = 0; i < 8; i++) {
          final y = rng.unit(i + 100) * h;
          final x0 = rng.unit(i + 200) * w * .6;
          final len = w * (.2 + rng.unit(i + 300) * .35);
          canvas.drawLine(
            Offset(x0, y),
            Offset(x0 + len, y + rng.signed(i + 400) * h * .04),
            Paint()
              ..color = dark.withValues(alpha: .065)
              ..strokeWidth = math.max(.6, w * .003),
          );
        }
        break;
      case CoverFinishKind.paper:
        // 纸面：短纤维 + 极细的纸屑斑点。
        final n = (w * h / 520).round().clamp(18, 140);
        for (var i = 0; i < n; i++) {
          final x0 = rng.unit(i * 3 + 1) * w;
          final y0 = rng.unit(i * 3 + 2) * h;
          final len = w * (.03 + rng.unit(i * 3 + 3) * .08);
          final dy = rng.signed(i + 500) * h * .008;
          final isLight = i.isEven;
          canvas.drawLine(
            Offset(x0, y0),
            Offset(x0 + len, y0 + dy),
            Paint()
              ..color = (isLight ? light : dark)
                  .withValues(alpha: isLight ? .036 : .042)
              ..strokeWidth = math.max(.45, w * .0024),
          );
        }
        final speck = Paint()..color = goldLight.withValues(alpha: .06);
        for (var i = 0; i < 36; i++) {
          canvas.drawCircle(
            Offset(rng.unit(i * 2 + 900) * w, rng.unit(i * 2 + 901) * h),
            math.max(.4, w * .0026),
            speck,
          );
        }
        break;
    }
    canvas.restore();
  }

  // ---------------------------------------------------------------------------
  // 有图封面的精装书壳边
  // ---------------------------------------------------------------------------

  /// 在封面图外圈压一道精装书壳边：按款式取布/皮/纸的深色包边，
  /// 内沿一道细金线，画面仍占绝对主体。
  static void paintCaseEdge(Canvas canvas, Rect face, int seed) {
    final w = face.width;
    final h = face.height;
    if (w < 24 || h < 24) return;
    final kind = finishForSeed(seed);
    final band = math.max(1.8, w * .021);
    final outer = Offset.zero & Size(w, h);
    final inner = outer.deflate(band);

    canvas.save();
    canvas.translate(face.left, face.top);
    final ring = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(outer)
      ..addRect(inner);
    canvas.save();
    canvas.clipPath(ring);
    canvas.drawRect(outer, Paint()..color = caseColor(kind));
    // 包边也带一点同款材质纹理。
    _paintGrain(canvas, Size(w, h), kind, seed + 77);
    canvas.restore();

    // 外沿暗线、内沿细金线与压边高光。
    canvas.drawRect(
      outer.deflate(.4),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = clothDeep.withValues(alpha: .55),
    );
    canvas.drawRect(
      inner,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = math.max(.7, band * .26)
        ..color = gold.withValues(alpha: .58),
    );
    canvas.drawLine(
      inner.topLeft + Offset(0, -band * .42),
      inner.topRight + Offset(0, -band * .42),
      Paint()
        ..color = goldLight.withValues(alpha: .12)
        ..strokeWidth = .7,
    );
    canvas.restore();
  }

  static Path _diamond(Offset c, double r) => Path()
    ..moveTo(c.dx, c.dy - r)
    ..lineTo(c.dx + r * .72, c.dy)
    ..lineTo(c.dx, c.dy + r)
    ..lineTo(c.dx - r * .72, c.dy)
    ..close();
}

/// 统一封面的实时绘制入口（`DemoCover`、续读卡缩略图共用）。
class DefaultCoverPainter extends CustomPainter {
  const DefaultCoverPainter({
    required this.title,
    required this.author,
    required this.seed,
    this.fontFamily = 'NotoSerifSC',
    this.fontFamilyFallback = BookTheme.serifFallback,
  });

  final String title;
  final String author;
  final int seed;
  final String fontFamily;
  final List<String> fontFamilyFallback;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    CoverDesign.paintDefault(
      canvas,
      Offset.zero & size,
      title: title,
      author: author,
      seed: seed,
      fontFamily: fontFamily,
      fontFamilyFallback: fontFamilyFallback,
    );
  }

  @override
  bool shouldRepaint(covariant DefaultCoverPainter old) =>
      old.title != title ||
      old.author != author ||
      old.seed != seed ||
      old.fontFamily != fontFamily ||
      !listEquals(old.fontFamilyFallback, fontFamilyFallback);
}

/// 有图封面的精装书壳边绘制入口（`DemoCover` 在真封面上叠这一层）。
class CoverCaseEdgePainter extends CustomPainter {
  const CoverCaseEdgePainter({required this.seed});

  final int seed;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    CoverDesign.paintCaseEdge(canvas, Offset.zero & size, seed);
  }

  @override
  bool shouldRepaint(covariant CoverCaseEdgePainter old) => old.seed != seed;
}
