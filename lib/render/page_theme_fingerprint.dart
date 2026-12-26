import '../theme/book_theme.dart';

/// 版式/纸面/墨色等「画出来长什么样」的主题字段指纹。
///
/// [BookTheme] 没有值相等（`==` 是引用相等），而阅读页会在多帧之间复用主题
/// 实例，避免收放工具栏等无关重建触发整页重绘。只比较引用很脆弱：一旦某个
/// 路径复用了实例却改了字段（或缓存把两份新实例当成同一份），旧画面就会被
/// 继续沿用，直到别的操作（例如翻页重建图层）才刷新。
///
/// 需要判断「主题视觉上是否变了」的地方一律用这个值指纹，而不是 `identical`
/// 或 `!=`。新增会参与绘制的主题字段时，记得同步加到这里。
String pageThemeFingerprint(BookTheme theme) => <Object>[
      // —— 纸与墨 ——
      theme.paper.toARGB32(),
      theme.paperBack.toARGB32(),
      theme.paperEdgeTint.toARGB32(),
      theme.highlightTint.toARGB32(),
      theme.shadowTint.toARGB32(),
      theme.ink.toARGB32(),
      theme.inkFaint.toARGB32(),
      theme.selectionColor.toARGB32(),
      theme.accent.toARGB32(),
      theme.onAccent.toARGB32(),
      theme.sheet.toARGB32(),
      theme.line.toARGB32(),
      // —— 版式 ——
      theme.pageMargin,
      theme.fontFamily,
      theme.bodySize,
      theme.lineHeight,
      theme.letterSpacing,
      theme.paragraphIndent,
      theme.paragraphSpacing,
      theme.chapterTitleSize,
      theme.chapterTitleSpacing,
      theme.hangPunctuation,
      // —— 装订与形体 ——
      theme.spineThickness,
      theme.pageCurvature,
      theme.pageEdgeHighlight,
      theme.cornerCurl,
      theme.gutterShadow,
      // —— 质感与光影 ——
      theme.fiberStrength,
      theme.inkNoise,
      theme.lightAngle,
      theme.selectionIrregularity,
      theme.leafScale,
      theme.leafShadowMin,
      theme.leafShadowMax,
      theme.sunRadiusRatio,
      theme.turnJitter,
    ].join('|');
