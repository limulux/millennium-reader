import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../models/book_data.dart';
import '../randomness/seeded_rng.dart';
import '../render/texture_store.dart';
import '../theme/book_theme.dart';
import '../theme/shelf_theme.dart';
import 'spine_title.dart';

part 'spine_title_fit.dart';
part 'wood_shelf_painter.dart';
part 'shelf_painters.dart';

/// 书柜立梃宽度（逻辑像素；不随 [ShelfTheme.scaled] 缩放）。
///
/// 与 [WoodShelfPainter.paintStiles] 保持一致；书架把柔光裁进内腔时也要
/// 用到这个宽度，不能两边各写一个数。
const double kShelfStileWidth = 9.0;

/// 顶冠高度（逻辑像素；与 [WoodShelfPainter] 的 `_paintCrown` 一致）。
const double kShelfCrownHeight = 12.0;

/// 书脊竖排书名的一组「完整显示」排版。
///
/// 约束：全部字符都要画进可用区域（不截断、不画省略号）。列数从 1 往上
/// 逐个试，取可用字号最大的方案；字号相同则优先列数少的。
@immutable
class SpineTitleFit {
  const SpineTitleFit({
    required this.fontSize,
    required this.columns,
    required this.perColumn,
    required this.usableWidth,
    required this.usableHeight,
  });

  final double fontSize;
  final int columns;
  final int perColumn;
  final double usableWidth;
  final double usableHeight;

  int get capacity => columns * perColumn;
  double get blockWidth => columns * fontSize * kSpineColumnFactor;
  double get blockHeight => perColumn * fontSize * kSpineLineFactor;
}

/// 为竖排中文 / 混排书名求一个不裁字的排版。
///
/// 窄书脊 + 长书名时允许用更小的字号、更多列，而不是把字挤出书脊外。
SpineTitleFit fitSpineTitle({
  required int charCount,
  required double width,
  required double height,
  required bool hasVolume,
  double maxFont = 26.0,
}) {
  final usableWidth = math.max(1.0, width * 0.90);
  final top = spineTitleTop(height);
  final bottom = spineTitleBottom(height, hasVolume);
  final usableHeight = math.max(1.0, bottom - top);
  if (charCount <= 0) {
    return SpineTitleFit(
      fontSize: 8.0,
      columns: 1,
      perColumn: 0,
      usableWidth: usableWidth,
      usableHeight: usableHeight,
    );
  }

  // 短书名可以略大一点；多列时仍受 usableWidth 约束，不会挤出书脊。
  final cap = (width * 0.70).clamp(8.0, maxFont);
  var bestFont = 0.0;
  var bestCols = 1;
  // 列数上限 64：再长的名字也会被缩到极小字号，循环保持常数级。
  final maxCols = math.min(charCount, 64);
  for (var cols = 1; cols <= maxCols; cols++) {
    final perCol = (charCount / cols).ceil();
    final byHeight = usableHeight / (perCol * kSpineLineFactor);
    final byWidth = usableWidth / (cols * kSpineColumnFactor);
    final fs = math.min(byHeight, byWidth);
    if (fs > bestFont + 1e-9) {
      bestFont = fs;
      bestCols = cols;
    }
  }
  final fontSize = math.min(bestFont, cap);
  return SpineTitleFit(
    fontSize: fontSize,
    columns: bestCols,
    perColumn: (charCount / bestCols).ceil(),
    usableWidth: usableWidth,
    usableHeight: usableHeight,
  );
}

/// 书脊绘制：布面 + 暖光受光 + 圆背明暗 + 书头布 + 烫金细线 + 自适应竖排书名 + 卷号。
///
/// 全部随机量来自 [seed]（书籍 id 派生），重绘不变。
class SpinePainter extends CustomPainter {
  SpinePainter({
    required this.book,
    required this.theme,
    required this.shelfTheme,
    required this.seed,
  }) : super(repaint: TextureStore.revision);

  final BookData book;
  final BookTheme theme;
  final ShelfTheme shelfTheme;
  final int seed;

  static final Map<String, TextPainter> _glyphCache = <String, TextPainter>{};
  static const int _glyphCacheLimit = 4096;

  static TextPainter _glyph(String key, TextStyle style, String text) {
    final cached = _glyphCache[key];
    if (cached != null) return cached;
    if (_glyphCache.length > _glyphCacheLimit) _glyphCache.clear();
    final tp = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    _glyphCache[key] = tp;
    return tp;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    if (w <= 0 || h <= 0) return;
    final rect = Offset.zero & size;
    // 书脊四角做小圆角（上大下小），取代原来刀切一样的直角。
    final rTop = (w * 0.22).clamp(2.2, 8.0);
    final rBottom = (w * 0.12).clamp(1.2, 4.5);
    final shape = RRect.fromRectAndCorners(
      rect,
      topLeft: Radius.circular(rTop),
      topRight: Radius.circular(rTop),
      bottomLeft: Radius.circular(rBottom),
      bottomRight: Radius.circular(rBottom),
    );
    canvas.save();
    canvas.clipRRect(shape, doAntiAlias: true);
    final rng = SeededRng(seed);
    final title = parseSpineTitle(book.title);
    final base = shelfBaseColor(shelfTheme, book);
    // 灯光从上方偏左打来：高光偏暖白，暗部偏红黑。
    final warmLight = Color.lerp(theme.highlightTint, shelfTheme.lamp, 0.72)!;
    final deepShade = Color.lerp(theme.shadowTint, const Color(0xFF0C0704), 0.55)!;

    // 1) 布面底色
    canvas.drawRect(rect, Paint()..color = base);

    // 1b) 布面织纹：织纹本身规则，可以直接平铺
    final cloth = TextureStore.cloth;
    if (cloth != null && shelfTheme.clothStrength > 0) {
      final s = shelfTheme.clothScale;
      canvas.drawRect(
        rect,
        Paint()
          ..shader = ui.ImageShader(
            cloth,
            TileMode.repeated,
            TileMode.repeated,
            Matrix4.diagonal3Values(s, s, 1).storage,
          )
          ..colorFilter = TextureStore.neutralFilter(
            TextureStore.clothMean,
            strength: shelfTheme.clothStrength,
          )
          ..blendMode = BlendMode.multiply,
      );
    }

    // 1c) 受光：书脊顶端被灯打亮，书脚沉进暗部。
    //     强度刻意压低，避免把布面织纹整体盖糊。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, h),
          <Color>[
            warmLight.withValues(alpha: .13),
            warmLight.withValues(alpha: .05),
            warmLight.withValues(alpha: .01),
            deepShade.withValues(alpha: .05),
            deepShade.withValues(alpha: .18),
            deepShade.withValues(alpha: .22),
          ],
          const <double>[0, .16, .42, .68, .88, 1],
        ),
    );

    // 2) 圆背明暗：左缘暗 → 左中受光 → 偏右亮 → 右侧背光 → 右缘最暗。
    //     边缘压暗改成更长的缓入缓出（圆背柔光），不在一两像素里猛地变黑。
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(w, 0),
          <Color>[
            deepShade.withValues(alpha: .18),
            deepShade.withValues(alpha: .10),
            deepShade.withValues(alpha: .03),
            deepShade.withValues(alpha: .00),
            warmLight.withValues(alpha: .09),
            warmLight.withValues(alpha: .03),
            deepShade.withValues(alpha: .00),
            deepShade.withValues(alpha: .07),
            deepShade.withValues(alpha: .17),
            deepShade.withValues(alpha: .23),
          ],
          const <double>[0, .05, .15, .26, .38, .56, .72, .86, .96, 1],
        ),
    );

    // 横向柔线：烫金线 / 书头布压边都不直接顶到左右边缘，末端渐隐，
    // 避免「硬线切边」。
    void softHLine(double y, Color color, double alpha, double thickness) {
      canvas.drawLine(
        Offset(0, y),
        Offset(w, y),
        Paint()
          ..strokeWidth = thickness
          ..shader = ui.Gradient.linear(
            Offset(0, y),
            Offset(w, y),
            <Color>[
              color.withValues(alpha: 0),
              color.withValues(alpha: alpha * .72),
              color.withValues(alpha: alpha),
              color.withValues(alpha: alpha * .72),
              color.withValues(alpha: 0),
            ],
            const <double>[0, .10, .5, .90, 1],
          ),
      );
    }

    // 3) 装帧款式：由 seed 稳定选一种（只变饰线 / 书头布 / 小结件，不改底色）。
    final binding = spineBindingStyleForSeed(seed);
    final wideHead = binding == SpineBindingStyle.banded;

    // 书头布：顶端一条小织带；「带饰」款略宽，并织入两道细经线。
    final head = wideHead
        ? (h * 0.034).clamp(4.6, 9.0)
        : (h * 0.022).clamp(3.0, 6.0);
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, head),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset.zero,
          Offset(0, head),
          <Color>[
            Color.lerp(base, warmLight, .22)!,
            Color.lerp(base, deepShade, .28)!,
            Color.lerp(base, deepShade, .58)!,
          ],
          const <double>[0, .45, 1],
        ),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, head * .32, w, head * .30),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          Offset(w, 0),
          <Color>[
            warmLight.withValues(alpha: 0),
            Color.lerp(base, warmLight, .45)!.withValues(alpha: .38),
            warmLight.withValues(alpha: 0),
          ],
          const <double>[.08, .5, .92],
        ),
    );
    if (wideHead) {
      for (final f in const <double>[.24, .72]) {
        softHLine(
          head * f,
          Color.lerp(base, warmLight, .55)!,
          .30,
          math.max(.8, head * .11),
        );
      }
    }
    softHLine(head + .5, deepShade, .42, 1.1);
    // 书脚印：从透明渐入的暗部 + 极淡的纸口高光
    canvas.drawRect(
      Rect.fromLTWH(0, h - 4.5, w, 4.5),
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, h - 4.5),
          Offset(0, h),
          <Color>[
            deepShade.withValues(alpha: 0),
            deepShade.withValues(alpha: .16),
            deepShade.withValues(alpha: .34),
          ],
          const <double>[0, .55, 1],
        ),
    );
    softHLine(h - 4.4, warmLight, .11, .8);

    // 4) 烫金饰线：每本书脊上下呼应；卷号区用上下双线框住。
    final gold = shelfTheme.brass;
    final foil = Color.lerp(gold, warmLight, .34)!;
    final hairW = (h * .0042).clamp(.8, 1.1);
    final ruleW = (h * .0060).clamp(.95, 1.35);
    void rule(double y, {double alpha = .60, double? thickness}) {
      softHLine(y, foil, alpha, thickness ?? ruleW);
    }

    // 顶部：一粗一细双金线。位置在书头布之下、标题区（.112h）之上。
    final topY1 = h * .058;
    final topY2 = h * .074;
    rule(topY1, alpha: .64);
    rule(topY2, alpha: .36, thickness: hairW);

    final volume = title.volume;
    // 底部：无独立卷号 → .904/.920 双线；有独立卷号 → 卷号框上 .646/.662、
    // 下 .878/.894，再在 .946 落一枚小结件收尾（与顶部呼应）。
    final showsVolume = spineShowsVolumeNumber(title);
    final lateTop1 = showsVolume ? h * .646 : h * .904;
    final lateTop2 = showsVolume ? h * .662 : h * .920;
    final lateBot1 = showsVolume ? h * .878 : null;
    final lateBot2 = showsVolume ? h * .894 : null;
    rule(lateTop1, alpha: .64);
    rule(lateTop2, alpha: .36, thickness: hairW);
    if (lateBot1 != null) {
      rule(lateBot1, alpha: .64);
      rule(lateBot2!, alpha: .36, thickness: hairW);
    }

    // 「书口线」款：上下双线两端加短竖线，把横线收成小框（不碰标题/卷号）。
    if (binding == SpineBindingStyle.ruled) {
      final tickPaint = Paint()
        ..strokeWidth = hairW
        ..color = foil.withValues(alpha: .46);
      void ticks(double y1, double y2) {
        for (final x in <double>[w * .15, w * .85]) {
          canvas.drawLine(Offset(x, y1), Offset(x, y2), tickPaint);
        }
      }

      ticks(topY1, topY2);
      ticks(lateTop1, lateTop2);
      if (lateBot1 != null) ticks(lateBot1, lateBot2!);
    }

    // 小结件：顶部（双线与标题之间）和底部（双线与书脚之间）各一枚。
    final orn = (h * .011).clamp(1.8, 4.2);
    final topOrnY = h * .093;
    final botOrnY = h * .946;
    void ornament(double cy) {
      switch (binding) {
        case SpineBindingStyle.classic:
          paintSpineDiamond(canvas, Offset(w / 2, cy), orn * .92, foil,
              alpha: .66);
          paintSpineDot(canvas, Offset(w / 2 - orn * 2.5, cy), orn * .30, foil,
              .44);
          paintSpineDot(canvas, Offset(w / 2 + orn * 2.5, cy), orn * .30, foil,
              .44);
        case SpineBindingStyle.banded:
          paintSpineDiamond(canvas, Offset(w / 2, cy), orn * 1.10, foil,
              alpha: .58, hollow: true);
          paintSpineDot(canvas, Offset(w / 2, cy), orn * .34, foil, .74);
        case SpineBindingStyle.ruled:
          paintSpineDot(canvas, Offset(w / 2 - orn * 2.2, cy), orn * .28, foil,
              .42);
          paintSpineDot(canvas, Offset(w / 2, cy), orn * .44, foil, .70);
          paintSpineDot(canvas, Offset(w / 2 + orn * 2.2, cy), orn * .28, foil,
              .42);
      }
    }

    ornament(topOrnY);
    ornament(botOrnY);

    // 5) 竖排书名（自适应字号，绝不出省略号）
    final ink = spineFoilInk(base, gold, warmLight);
    final lightCloth = spineClothIsLight(base);
    _paintTitle(canvas, size, title, ink, deepShade, lightCloth);

    // 6) 卷号：双线框住的一枚衬线数字，与书名同一烫金墨色。
    if (showsVolume && volume != null) {
      final label = '$volume';
      final fontSize = (w * 0.56).clamp(11.0, 24.0);
      final style = TextStyle(
        color: ink.withValues(alpha: .97),
        fontSize: fontSize,
        fontFamily: theme.fontFamily,
        fontFamilyFallback: BookTheme.serifFallback,
        fontWeight: FontWeight.w700,
        height: 1.0,
        shadows: <Shadow>[
          Shadow(
            color: deepShade.withValues(alpha: lightCloth ? .34 : .28),
            offset: const Offset(0.35, 0.5),
            blurRadius: 0.5,
          ),
        ],
      );
      final tp = _glyph(
        'v|$label|${fontSize.toStringAsFixed(2)}|${ink.toARGB32()}'
        '|${theme.fontFamily}|$lightCloth',
        style,
        label,
      );
      canvas.save();
      canvas.translate(w / 2, h * .766);
      final fit = math.min(1.0, (w * .84) / math.max(tp.width, 0.001));
      canvas.scale(fit);
      tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
      canvas.restore();
    }

    // 7) 读到一半的丝带书签：从书头垂下来，落在书脊上
    if (book.isLastOpened) {
      final rw = (w * 0.17).clamp(2.2, 6.0);
      final rx = w * 0.70;
      final ry = h * 0.105;
      final path = Path()
        ..moveTo(rx - rw, 0)
        ..lineTo(rx + rw, 0)
        ..lineTo(rx + rw, ry)
        ..lineTo(rx, ry - rw * 1.15)
        ..lineTo(rx - rw, ry)
        ..close();
      canvas.drawPath(
        path,
        Paint()
          ..shader = ui.Gradient.linear(
            Offset(rx - rw, 0),
            Offset(rx + rw, 0),
            <Color>[
              Color.lerp(shelfTheme.ribbon, const Color(0xFF000000), .30)!,
              shelfTheme.ribbon,
              Color.lerp(shelfTheme.ribbon, warmLight, .28)!,
            ],
            const <double>[0, .5, 1],
          ),
      );
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = .6
          ..color = const Color(0x66000000),
      );
    }

    // 8) 磨损：细划痕 + 边缘发白
    final wear = shelfTheme.wearStrength;
    for (var i = 0; i < 18; i++) {
      final x = rng.unit(i * 5 + 2) * w;
      final y = rng.unit(i * 5 + 3) * h;
      final len = 4 + rng.unit(i * 5 + 4) * 22;
      final a = rng.unit(i * 5 + 5) * wear * 0.45;
      canvas.drawLine(
        Offset(x, y),
        Offset(x + rng.signed(i * 5 + 6) * 2, y + len),
        Paint()
          ..color = warmLight.withValues(alpha: a)
          ..strokeWidth = 0.8,
      );
    }
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w, 2.5),
      Paint()..color = warmLight.withValues(alpha: 0.10 * wear * 3),
    );
    // 8b) 一圈极淡的内缘柔光，让轮廓不显得刀切（配合圆角）。
    canvas.drawRRect(
      shape.deflate(0.6),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = warmLight.withValues(alpha: .07),
    );
    canvas.restore();
  }

  /// 竖排书名：按「这本书的可用高度」算字号。
  ///
  /// 书脊只显示 [SpineTitle.spineLabel] 的短标签（最多约 10 字，有「第X部」时
  /// 优先保留部号）。短标签一般一列就能宽松放下；极窄书脊仍放不下时才退回
  /// 多列 fit。绝不画省略号。
  void _paintTitle(
    Canvas canvas,
    Size size,
    SpineTitle title,
    Color ink,
    Color deepShade,
    bool lightCloth,
  ) {
    final w = size.width, h = size.height;
    final hasVol = spineShowsVolumeNumber(title);
    final top = h * 0.112;
    final bottom = hasVol ? h * 0.610 : h * 0.872;
    final usable = bottom - top;
    if (usable <= 4) return;

    final label = title.spineLabel();
    // 英文（拉丁为主）书名：单词横写、整行旋转 90° 沿书脊竖放，可换行。
    if (isLatinTitle(label)) {
      _paintLatinTitle(canvas, size, label, hasVol, ink, deepShade, lightCloth);
      return;
    }

    final tokens = label.characters.toList();
    final chars =
        tokens.where((c) => c.trim().isNotEmpty).toList(growable: false);
    if (chars.isEmpty) return;
    final gapCount = tokens.length - chars.length;

    // 烫金墨色：更暖的象牙金；阴影只留一道很轻的压印暗边（原来 .45 偏重，
    // 字看着发脏）。浅色布面略加一点暗边，保证象牙白也压得住。
    final color = ink.withValues(alpha: .97);
    final shadowAlpha = lightCloth ? .34 : .28;
    TextStyle styleFor(double fontSize) => TextStyle(
          color: color,
          fontSize: fontSize,
          fontFamily: theme.fontFamily,
          fontFamilyFallback: BookTheme.serifFallback,
          fontWeight: FontWeight.w600,
          height: 1.0,
          shadows: <Shadow>[
            Shadow(
              color: deepShade.withValues(alpha: shadowAlpha),
              offset: const Offset(0.35, 0.5),
              blurRadius: 0.5,
            ),
          ],
        );

    // 标签里的空格是一个比字略小的留白（放在主书名与「第X部」之间或末尾），
    // 读起来有停顿，也表明「后面还有，只是没写满」。
    const gapFactor = 0.46;
    // 短名（≤4 字）可以略大一点，更有「一本书」的分量；长名仍按可用空间收。
    final cap = (w * (chars.length <= 4 ? 0.72 : 0.66)).clamp(8.0, 27.0);
    final units = chars.length + gapCount * gapFactor;
    final singleFont = math.min(
      usable / (units * kSpineLineFactor),
      (w * 0.90) / kSpineColumnFactor,
    );
    if (singleFont >= 7.5) {
      final fontSize = math.min(singleFont, cap);
      final style = styleFor(fontSize);
      final cell = fontSize * kSpineLineFactor;
      final gap = cell * gapFactor;
      final total = chars.length * cell + gapCount * gap;
      final tag = 't|${theme.fontFamily}|${fontSize.toStringAsFixed(2)}'
          '|${color.toARGB32()}';
      var y = top + (usable - total) / 2;
      for (final token in tokens) {
        if (token.trim().isEmpty) {
          y += gap;
          continue;
        }
        final tp = _glyph('$tag|$token', style, token);
        tp.paint(
            canvas, Offset(w / 2 - tp.width / 2, y + (cell - tp.height) / 2));
        y += cell;
      }
      return;
    }

    // 兜底：极窄书脊 + 10 字仍放不下 → 退回多列 fit（不留字间空格）。
    final fit = fitSpineTitle(
      charCount: chars.length,
      width: w,
      height: h,
      hasVolume: hasVol,
    );
    final cols = fit.columns;
    final fontSize = fit.fontSize;
    final perCol = fit.perColumn;
    final style = styleFor(fontSize);
    final cell = fontSize * kSpineLineFactor;
    final tag =
        't|${theme.fontFamily}|${fontSize.toStringAsFixed(2)}|${color.toARGB32()}';
    final colStep = fontSize * kSpineColumnFactor;
    // 最右列排前 perCol 个字，往左依次排后续列（古书从右往左）。
    final rightX = (w + cols * colStep) / 2 - colStep / 2;
    for (var c = 0; c < cols; c++) {
      final start = c * perCol;
      if (start >= chars.length) break;
      final end = math.min(start + perCol, chars.length);
      final col = chars.sublist(start, end);
      final x = rightX - c * colStep;
      var y = top + (usable - col.length * cell) / 2;
      for (final ch in col) {
        final tp = _glyph('$tag|$ch', style, ch);
        tp.paint(
            canvas, Offset(x - tp.width / 2, y + (cell - tp.height) / 2));
        y += cell;
      }
    }
  }

  /// 英文书名：单词横写，整行旋转 90° 沿书脊竖放；长书名按单词换行。
  ///
  /// 与中文竖排一致，从上往下读；字母保持单词的横向连续性，不再逐字母竖堆。
  void _paintLatinTitle(
    Canvas canvas,
    Size size,
    String label,
    bool hasVol,
    Color ink,
    Color deepShade,
    bool lightCloth,
  ) {
    final w = size.width, h = size.height;
    final top = h * 0.112;
    final bottom = hasVol ? h * 0.610 : h * 0.872;
    final usableH = bottom - top; // 书脊纵向可用：单行文字的横向宽度
    if (usableH <= 4) return;

    final words = label
        .split(RegExp(r'\s+'))
        .where((e) => e.isNotEmpty)
        .toList();
    if (words.isEmpty) return;

    const lineFactor = 1.08;
    const spaceFactor = 0.30;
    final maxByWidth = (w * 0.68).clamp(8.0, 27.0);
    final maxAcross = w * 0.68; // 行数方向（书脊横向）

    final color = ink.withValues(alpha: .97);
    final shadowAlpha = lightCloth ? .34 : .28;
    TextStyle styleFor(double fs) => TextStyle(
          color: color,
          fontSize: fs,
          fontFamily: theme.fontFamily,
          fontFamilyFallback: BookTheme.serifFallback,
          fontWeight: FontWeight.w600,
          height: 1.0,
          shadows: <Shadow>[
            Shadow(
              color: deepShade.withValues(alpha: shadowAlpha),
              offset: const Offset(0.35, 0.5),
              blurRadius: 0.5,
            ),
          ],
        );

    double wordWidth(String word, double fs) => _glyph(
          'ltw|${theme.fontFamily}|${fs.toStringAsFixed(2)}|$word',
          styleFor(fs),
          word,
        ).width;

    // 给定字号，把单词贪心排成若干行，每行宽度 ≤ usableH
    List<String> wrap(double fs) {
      final lines = <String>[];
      var cur = <String>[];
      var curW = 0.0;
      for (final word in words) {
        final ww = wordWidth(word, fs);
        final added = cur.isEmpty ? ww : curW + fs * spaceFactor + ww;
        if (cur.isNotEmpty && added > usableH) {
          lines.add(cur.join(' '));
          cur = [word];
          curW = ww;
        } else {
          cur.add(word);
          curW = added;
        }
      }
      if (cur.isNotEmpty) lines.add(cur.join(' '));
      return lines;
    }

    // 从大到小找能整体放下的字号；最小字号以下再逐级缩小，保证不丢词。
    var chosen = 0.0;
    var lines = <String>[];
    for (var fs = maxByWidth; fs >= 4.5; fs -= 0.25) {
      final ls = wrap(fs);
      if (ls.length * (fs * lineFactor) <= maxAcross + 1e-6) {
        chosen = fs;
        lines = ls;
        break;
      }
    }
    if (chosen <= 0) {
      chosen = 4.5;
      lines = wrap(chosen);
      while (chosen > 2.0 &&
          lines.length * (chosen * lineFactor) > maxAcross + 1e-6) {
        chosen -= 0.25;
        lines = wrap(chosen);
      }
      // 只有极端长名缩到 2px 仍放不下时，才只保留能放下的行。
      final lineH = chosen * lineFactor;
      final maxLines = (maxAcross / lineH).floor().clamp(1, 999);
      if (lines.length > maxLines) lines = lines.sublist(0, maxLines);
    }
    final lineH = chosen * lineFactor;
    if (lines.isEmpty) return;

    final style = styleFor(chosen);
    canvas.save();
    canvas.translate(w / 2, top + usableH / 2);
    canvas.rotate(math.pi / 2); // 文字沿书脊自上而下
    final totalAcross = lines.length * lineH;
    var y = -totalAcross / 2;
    for (final line in lines) {
      final tp = _glyph(
        'lt|${theme.fontFamily}|${chosen.toStringAsFixed(2)}'
        '|${color.toARGB32()}|$line',
        style,
        line,
      );
      tp.paint(canvas, Offset(-tp.width / 2, y + (lineH - tp.height) / 2));
      y += lineH;
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant SpinePainter old) =>
      old.book.id != book.id ||
      old.book.isLastOpened != book.isLastOpened ||
      old.book.title != book.title ||
      old.seed != seed ||
      old.theme != theme ||
      old.shelfTheme != shelfTheme;
}

/// Separates a volume designation for the spine’s lower label.
(String, String?) spineTitleParts(String title) {
  final roman = RegExp(r"\s+([IVXⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩ]+)\s*$", caseSensitive: false).firstMatch(title);
  const numbers = {"I": 1, "II": 2, "III": 3, "IV": 4, "V": 5, "VI": 6, "VII": 7, "VIII": 8, "IX": 9, "X": 10, "Ⅰ": 1, "Ⅱ": 2, "Ⅲ": 3, "Ⅳ": 4, "Ⅴ": 5, "Ⅵ": 6, "Ⅶ": 7, "Ⅷ": 8, "Ⅸ": 9, "Ⅹ": 10};
  final romanNumber = numbers[roman?.group(1)?.toUpperCase()];
  final match = RegExp(r"第[零一二三四五六七八九十百〇两0-9]+[卷册冊集]").firstMatch(title)
      ?? RegExp(r"第[零一二三四五六七八九十百〇两0-9]+部").firstMatch(title);
  final volume = romanNumber != null ? "第$romanNumber卷" : match?.group(0);
  var main = title.trim();
  if (romanNumber != null && roman != null) main = main.substring(0, roman.start).trim();
  if (match != null) main = main.replaceFirst(match.group(0)!, "").trim();
  main = main.split(RegExp(r"[：:]")).first.trim();
  main = main.replaceAll(RegExp(r"[！! ]+$"), "").trim();
  return (main.isEmpty ? title.trim() : main, volume);
}
