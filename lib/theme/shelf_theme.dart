import 'package:flutter/foundation.dart' show listEquals;
import 'package:material_ui/material_ui.dart';

/// 书架视觉参数。
///
/// 与 [BookTheme] 分开的原因：书架是「物」而不是「书」，
/// 它的参数（布面配色、木纹、层板尺寸）不该污染阅读器主题。
/// 但同样遵守「参数集中、不散落硬编码」的原则。
@immutable
class ShelfTheme {
  const ShelfTheme({
    // —— 夜书房：墙、书柜、暖灯 ——
    this.woodWall = const Color(0xFF120D09),
    this.lamp = const Color(0xFFFFB45E),
    this.brass = const Color(0xFFD9B26A),
    this.ribbon = const Color(0xFFB4462F),
    this.woodBase = const Color(0xFF5E3D27),
    this.woodDark = const Color(0xFF2B1B11),
    this.woodLight = const Color(0xFF8A5C39),
    this.boardThickness = 14.0,
    this.bookHeight = 200.0,
    this.coverAspect = 0.68,
    this.minSpine = 20.0,
    this.maxSpine = 46.0,
    this.tiltDegrees = 1.6,
    this.ambientStrength = 0.28,
    this.dropShadow = 0.34,
    this.wearStrength = 0.30,
    this.titleFontRatio = 0.64,
    this.titleFontMax = 26.0,
    this.woodGrainStrength = 0.40,
    this.clothStrength = 0.60,
    this.clothScale = 0.30,
    // 暖调旧装帧：墨绿、藏蓝、朱砂、赭黄、酒红、胡桃、黛紫、墨黑。
    // 同一系列共用一色（按系列名哈希），不同系列自然错开。
    this.palette = const <Color>[
      Color(0xFF33503F),
      Color(0xFF263F58),
      Color(0xFF8E3B2D),
      Color(0xFFA57A44),
      Color(0xFF6E2E35),
      Color(0xFF6B4A33),
      Color(0xFF4B3A55),
      Color(0xFF2C2A28),
    ],
  });

  /// 书柜外的墙面底色（夜晚的墙）。
  final Color woodWall;

  /// 壁炉 / 台灯的暖光色，所有受光渐变都由它派生。
  final Color lamp;

  /// 烫金与黄铜件的颜色。
  final Color brass;

  /// 阅读标记丝带的颜色。
  final Color ribbon;

  final Color woodBase;
  final Color woodDark;
  final Color woodLight;

  final double boardThickness;
  final double bookHeight;

  /// 封面宽高比（宽 = 书高 × 该值）。
  final double coverAspect;

  /// 书脊厚度范围（由字数映射）。
  final double minSpine;
  final double maxSpine;

  /// 书脊最大倾斜角（±度）。
  final double tiltDegrees;

  final double ambientStrength;
  final double dropShadow;
  final double wearStrength;

  /// 竖排书名字号 = 书脊宽度 × [titleFontRatio]，上限 [titleFontMax]。
  final double titleFontRatio;
  final double titleFontMax;

  /// 木纹贴图强度（0 = 不画，1 = 全强度）。
  final double woodGrainStrength;

  /// 书脊布面织纹强度。
  final double clothStrength;

  /// 织纹贴图缩放：越小线距越密（真实书布约 0.5mm 线距）。
  final double clothScale;

  /// 布面配色池，按书籍 id 哈希选取。
  final List<Color> palette;

  static const ShelfTheme standard = ShelfTheme();

  /// 按视口整体缩放（书高、书脊厚度、层板厚度同步放大）。
  ///
  /// 只缩放「尺寸」，不缩放颜色与强度 —— 屏幕越大书越大，但光照关系不变。
  ShelfTheme scaled(double k) => ShelfTheme(
        woodWall: woodWall,
        lamp: lamp,
        brass: brass,
        ribbon: ribbon,
        woodBase: woodBase,
        woodDark: woodDark,
        woodLight: woodLight,
        boardThickness: boardThickness * k,
        bookHeight: bookHeight * k,
        coverAspect: coverAspect,
        minSpine: minSpine * k,
        maxSpine: maxSpine * k,
        tiltDegrees: tiltDegrees,
        ambientStrength: ambientStrength,
        dropShadow: dropShadow,
        wearStrength: wearStrength,
        titleFontRatio: titleFontRatio,
        titleFontMax: titleFontMax * k,
        woodGrainStrength: woodGrainStrength,
        clothStrength: clothStrength,
        clothScale: clothScale * k,
        palette: palette,
      );

  /// 字数 → 书脊厚度。
  double spineWidth(int totalChars) {
    final t = (totalChars / 600000.0).clamp(0.0, 1.0);
    return minSpine + (maxSpine - minSpine) * t;
  }

  /// 值相等：`scaled(k)` 每次都会新建实例（板厚/书高等按视口缩放），
  /// 但「参数没变」时两次构建在视觉上完全一样。painter 的 shouldRepaint
  /// 用 `!=` 比较主题实例，实现了值相等后，父级 setState（搜索、排序、
  /// 开书锁定等）不会再把整面木柜与所有书脊误判为「主题变了」而重绘。
  ///
  /// 只比较 [palette] 的内容（列表本身可能是不同的实例）。
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ShelfTheme &&
          other.woodWall == woodWall &&
          other.lamp == lamp &&
          other.brass == brass &&
          other.ribbon == ribbon &&
          other.woodBase == woodBase &&
          other.woodDark == woodDark &&
          other.woodLight == woodLight &&
          other.boardThickness == boardThickness &&
          other.bookHeight == bookHeight &&
          other.coverAspect == coverAspect &&
          other.minSpine == minSpine &&
          other.maxSpine == maxSpine &&
          other.tiltDegrees == tiltDegrees &&
          other.ambientStrength == ambientStrength &&
          other.dropShadow == dropShadow &&
          other.wearStrength == wearStrength &&
          other.titleFontRatio == titleFontRatio &&
          other.titleFontMax == titleFontMax &&
          other.woodGrainStrength == woodGrainStrength &&
          other.clothStrength == clothStrength &&
          other.clothScale == clothScale &&
          listEquals(other.palette, palette);

  @override
  int get hashCode => Object.hashAll(<Object?>[
        woodWall,
        lamp,
        brass,
        ribbon,
        woodBase,
        woodDark,
        woodLight,
        boardThickness,
        bookHeight,
        coverAspect,
        minSpine,
        maxSpine,
        tiltDegrees,
        ambientStrength,
        dropShadow,
        wearStrength,
        titleFontRatio,
        titleFontMax,
        woodGrainStrength,
        clothStrength,
        clothScale,
        Object.hashAll(palette),
      ]);
}
