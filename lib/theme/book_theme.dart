import 'package:material_ui/material_ui.dart';

double _lerpD(double a, double b, double t) => a + (b - a) * t;

/// 页边距。inner = 靠书脊一侧，outer = 靠切口一侧。
@immutable
class PageMargin {
  const PageMargin({
    required this.top,
    required this.bottom,
    required this.inner,
    required this.outer,
  });

  final double top;
  final double bottom;
  final double inner;
  final double outer;

  static const PageMargin standard =
      PageMargin(top: 44, bottom: 52, inner: 40, outer: 32);

  PageMargin copyWith({
    double? top,
    double? bottom,
    double? inner,
    double? outer,
  }) =>
      PageMargin(
        top: top ?? this.top,
        bottom: bottom ?? this.bottom,
        inner: inner ?? this.inner,
        outer: outer ?? this.outer,
      );

  @override
  bool operator ==(Object other) =>
      other is PageMargin &&
      other.top == top &&
      other.bottom == bottom &&
      other.inner == inner &&
      other.outer == outer;

  @override
  int get hashCode => Object.hash(top, bottom, inner, outer);

  @override
  String toString() => 'PageMargin($top,$bottom,$inner,$outer)';
}

/// 视觉参数唯一来源。
///
/// 硬性规则：painter / shader uniform / widget 里不允许出现颜色字面量或版式常量，
/// 一律从这里取。改一个数值必须只改这里。
@immutable
class BookTheme extends ThemeExtension<BookTheme> {
  const BookTheme({
    // —— 纸 ——
    this.paper = const Color(0xFFF4EFE4),
    this.paperBack = const Color(0xFFEBE4D3),
    this.paperEdgeTint = const Color(0xFFE6DFCE),
    this.highlightTint = const Color(0xFFFFFFFF),
    this.shadowTint = const Color(0xFF2A2622),
    // —— 墨 ——
    this.ink = const Color(0xFF2A2622),
    this.inkFaint = const Color(0xFF6E675E),
    this.selectionColor = const Color(0x553F6E9E),
    // —— 界面强调色与纸面层 ——
    this.accent = const Color(0xFFA6432E),
    this.onAccent = const Color(0xFFFFF8F0),
    this.sheet = const Color(0xFFFBF7EC),
    this.line = const Color(0x1F2A2622),
    // —— 版式 ——
    this.pageMargin = PageMargin.standard,
    this.fontFamily = 'NotoSerifSC',
    this.bodySize = 17.0,
    this.lineHeight = 1.72,
    this.letterSpacing = 0.2,
    this.paragraphIndent = 34.0,
    this.paragraphSpacing = 6.0,
    this.chapterTitleSize = 24.0,
    this.chapterTitleSpacing = 56.0,
    this.hangPunctuation = true,
    // —— 装订与形体 ——
    this.spineThickness = 14.0,
    this.pageCurvature = 0.16,
    this.pageEdgeHighlight = 1.5,
    this.cornerCurl = 0.06,
    this.gutterShadow = 0.34,
    // —— 质感 ——
    /// 纸纹贴图强度（直接作为 shader 的 uPaperStrength）。
    /// 0.20 左右：能看出纤维，但不吃掉文字对比度。
    this.fiberStrength = 0.20,
    this.inkNoise = 0.005,
    this.lightAngle = -0.62,
    this.selectionIrregularity = 1.2,
    // —— 环境光影（shader uniform 的唯一来源）——
    this.leafScale = 15.0,
    this.leafShadowMin = 0.045,
    this.leafShadowMax = 0.085,
    this.sunRadiusRatio = 0.85,
    // —— 随机扰动幅度（±比例）——
    this.turnJitter = 0.05,
  });

  // 纸
  final Color paper;
  final Color paperBack;
  final Color paperEdgeTint;
  final Color highlightTint;
  final Color shadowTint;

  // 墨
  final Color ink;
  final Color inkFaint;
  final Color selectionColor;

  /// 朱砂色：只用于当前项、进度、主操作，不做大面积铺色。
  final Color accent;
  final Color onAccent;

  /// 浮层纸面（比正文纸略亮一档）。
  final Color sheet;

  /// 分隔线 / 描边。
  final Color line;

  // 版式
  final PageMargin pageMargin;
  final String fontFamily;
  final double bodySize;
  final double lineHeight;
  final double letterSpacing;
  final double paragraphIndent;
  final double paragraphSpacing;
  final double chapterTitleSize;
  final double chapterTitleSpacing;
  final bool hangPunctuation;

  // 装订与形体
  final double spineThickness;
  final double pageCurvature;
  final double pageEdgeHighlight;
  final double cornerCurl;
  final double gutterShadow;

  // 质感
  final double fiberStrength;
  final double inkNoise;
  final double lightAngle;
  final double selectionIrregularity;

  // 环境光影
  /// 叶片尺度：全屏宽度上跨多少个噪声单元。越大斑块越碎。
  final double leafScale;

  /// 树影透明度区间（需求：0.15–0.30），随阳光强度插值。
  final double leafShadowMin;
  final double leafShadowMax;

  /// 阳光径向光斑半径 = 页面最长边 × 该比例。
  final double sunRadiusRatio;

  // 随机
  final double turnJitter;

  static const BookTheme standard = BookTheme();

  double get lineHeightPx => bodySize * lineHeight;

  double get titleLineHeightPx => chapterTitleSize * 1.4;

  /// 系统衬线字体回退链：未内置字体文件时仍能拿到「书」的质感。
  static const List<String> serifFallback = <String>[
    'Source Han Serif SC',
    'Noto Serif CJK SC',
    'Songti SC',
    'SimSun',
    'serif',
  ];

  TextStyle get bodyStyle => TextStyle(
        color: ink,
        fontSize: bodySize,
        height: lineHeight,
        fontFamily: fontFamily,
        fontFamilyFallback: serifFallback,
        letterSpacing: letterSpacing,
      );

  TextStyle get titleStyle => TextStyle(
        color: ink,
        fontSize: chapterTitleSize,
        height: 1.4,
        fontFamily: fontFamily,
        fontFamilyFallback: serifFallback,
        fontWeight: FontWeight.w600,
      );

  /// 单页视图的正文区（书脊在左，所以 inner 在左）。
  Rect contentRect(Size pageSize) => Rect.fromLTRB(
        pageMargin.inner,
        pageMargin.top,
        pageSize.width - pageMargin.outer,
        pageSize.height - pageMargin.bottom,
      );

  /// 参与分页缓存 key 的字段签名。改了这些值必须重算分页。
  String get layoutSignature => <String>[
        fontFamily,
        bodySize.toStringAsFixed(3),
        lineHeight.toStringAsFixed(3),
        letterSpacing.toStringAsFixed(3),
        paragraphIndent.toStringAsFixed(3),
        paragraphSpacing.toStringAsFixed(3),
        chapterTitleSize.toStringAsFixed(3),
        chapterTitleSpacing.toStringAsFixed(3),
        hangPunctuation.toString(),
        pageMargin.toString(),
      ].join('|');

  @override
  BookTheme copyWith({
    Color? paper,
    Color? paperBack,
    Color? paperEdgeTint,
    Color? highlightTint,
    Color? shadowTint,
    Color? ink,
    Color? inkFaint,
    Color? selectionColor,
    Color? accent,
    Color? onAccent,
    Color? sheet,
    Color? line,
    PageMargin? pageMargin,
    String? fontFamily,
    double? bodySize,
    double? lineHeight,
    double? letterSpacing,
    double? paragraphIndent,
    double? paragraphSpacing,
    double? chapterTitleSize,
    double? chapterTitleSpacing,
    bool? hangPunctuation,
    double? spineThickness,
    double? pageCurvature,
    double? pageEdgeHighlight,
    double? cornerCurl,
    double? gutterShadow,
    double? fiberStrength,
    double? inkNoise,
    double? lightAngle,
    double? selectionIrregularity,
    double? leafScale,
    double? leafShadowMin,
    double? leafShadowMax,
    double? sunRadiusRatio,
    double? turnJitter,
  }) =>
      BookTheme(
        paper: paper ?? this.paper,
        paperBack: paperBack ?? this.paperBack,
        paperEdgeTint: paperEdgeTint ?? this.paperEdgeTint,
        highlightTint: highlightTint ?? this.highlightTint,
        shadowTint: shadowTint ?? this.shadowTint,
        ink: ink ?? this.ink,
        inkFaint: inkFaint ?? this.inkFaint,
        selectionColor: selectionColor ?? this.selectionColor,
        accent: accent ?? this.accent,
        onAccent: onAccent ?? this.onAccent,
        sheet: sheet ?? this.sheet,
        line: line ?? this.line,
        pageMargin: pageMargin ?? this.pageMargin,
        fontFamily: fontFamily ?? this.fontFamily,
        bodySize: bodySize ?? this.bodySize,
        lineHeight: lineHeight ?? this.lineHeight,
        letterSpacing: letterSpacing ?? this.letterSpacing,
        paragraphIndent: paragraphIndent ?? this.paragraphIndent,
        paragraphSpacing: paragraphSpacing ?? this.paragraphSpacing,
        chapterTitleSize: chapterTitleSize ?? this.chapterTitleSize,
        chapterTitleSpacing: chapterTitleSpacing ?? this.chapterTitleSpacing,
        hangPunctuation: hangPunctuation ?? this.hangPunctuation,
        spineThickness: spineThickness ?? this.spineThickness,
        pageCurvature: pageCurvature ?? this.pageCurvature,
        pageEdgeHighlight: pageEdgeHighlight ?? this.pageEdgeHighlight,
        cornerCurl: cornerCurl ?? this.cornerCurl,
        gutterShadow: gutterShadow ?? this.gutterShadow,
        fiberStrength: fiberStrength ?? this.fiberStrength,
        inkNoise: inkNoise ?? this.inkNoise,
        lightAngle: lightAngle ?? this.lightAngle,
        selectionIrregularity:
            selectionIrregularity ?? this.selectionIrregularity,
        leafScale: leafScale ?? this.leafScale,
        leafShadowMin: leafShadowMin ?? this.leafShadowMin,
        leafShadowMax: leafShadowMax ?? this.leafShadowMax,
        sunRadiusRatio: sunRadiusRatio ?? this.sunRadiusRatio,
        turnJitter: turnJitter ?? this.turnJitter,
      );

  @override
  BookTheme lerp(ThemeExtension<BookTheme>? other, double t) {
    if (other is! BookTheme) return this;
    return BookTheme(
      paper: Color.lerp(paper, other.paper, t)!,
      paperBack: Color.lerp(paperBack, other.paperBack, t)!,
      paperEdgeTint: Color.lerp(paperEdgeTint, other.paperEdgeTint, t)!,
      highlightTint: Color.lerp(highlightTint, other.highlightTint, t)!,
      shadowTint: Color.lerp(shadowTint, other.shadowTint, t)!,
      ink: Color.lerp(ink, other.ink, t)!,
      inkFaint: Color.lerp(inkFaint, other.inkFaint, t)!,
      selectionColor: Color.lerp(selectionColor, other.selectionColor, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      sheet: Color.lerp(sheet, other.sheet, t)!,
      line: Color.lerp(line, other.line, t)!,
      pageMargin: PageMargin(
        top: _lerpD(pageMargin.top, other.pageMargin.top, t),
        bottom: _lerpD(pageMargin.bottom, other.pageMargin.bottom, t),
        inner: _lerpD(pageMargin.inner, other.pageMargin.inner, t),
        outer: _lerpD(pageMargin.outer, other.pageMargin.outer, t),
      ),
      fontFamily: t < 0.5 ? fontFamily : other.fontFamily,
      bodySize: _lerpD(bodySize, other.bodySize, t),
      lineHeight: _lerpD(lineHeight, other.lineHeight, t),
      letterSpacing: _lerpD(letterSpacing, other.letterSpacing, t),
      paragraphIndent: _lerpD(paragraphIndent, other.paragraphIndent, t),
      paragraphSpacing: _lerpD(paragraphSpacing, other.paragraphSpacing, t),
      chapterTitleSize: _lerpD(chapterTitleSize, other.chapterTitleSize, t),
      chapterTitleSpacing:
          _lerpD(chapterTitleSpacing, other.chapterTitleSpacing, t),
      hangPunctuation: t < 0.5 ? hangPunctuation : other.hangPunctuation,
      spineThickness: _lerpD(spineThickness, other.spineThickness, t),
      pageCurvature: _lerpD(pageCurvature, other.pageCurvature, t),
      pageEdgeHighlight: _lerpD(pageEdgeHighlight, other.pageEdgeHighlight, t),
      cornerCurl: _lerpD(cornerCurl, other.cornerCurl, t),
      gutterShadow: _lerpD(gutterShadow, other.gutterShadow, t),
      fiberStrength: _lerpD(fiberStrength, other.fiberStrength, t),
      inkNoise: _lerpD(inkNoise, other.inkNoise, t),
      lightAngle: _lerpD(lightAngle, other.lightAngle, t),
      selectionIrregularity:
          _lerpD(selectionIrregularity, other.selectionIrregularity, t),
      leafScale: _lerpD(leafScale, other.leafScale, t),
      leafShadowMin: _lerpD(leafShadowMin, other.leafShadowMin, t),
      leafShadowMax: _lerpD(leafShadowMax, other.leafShadowMax, t),
      sunRadiusRatio: _lerpD(sunRadiusRatio, other.sunRadiusRatio, t),
      turnJitter: _lerpD(turnJitter, other.turnJitter, t),
    );
  }
}
