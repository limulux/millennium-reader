import 'package:characters/characters.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'kinsoku.dart';

/// 断行草稿：段内相对偏移（UTF-16），尚未换算成章节全局偏移。
@immutable
class LineDraft {
  const LineDraft({
    required this.text,
    required this.start,
    required this.end,
    required this.width,
    required this.indent,
    required this.hangingWidth,
    required this.isFirst,
    required this.isLast,
  });

  final String text;

  /// 段内 UTF-16 区间 [start, end)。
  final int start;
  final int end;

  /// 文字自身宽度（不含缩进）。
  final double width;

  /// 本行缩进（首行 = 段落缩进，其余 = 0）。
  final double indent;

  /// 行末悬挂标点超出右边界的宽度（绘制时不被裁掉）。
  final double hangingWidth;

  final bool isFirst;
  final bool isLast;

  /// 含缩进的占位宽度。
  double get occupiedWidth => indent + width;

  LineDraft copyWith({bool? isLast}) => LineDraft(
        text: text,
        start: start,
        end: end,
        width: width,
        indent: indent,
        hangingWidth: hangingWidth,
        isFirst: isFirst,
        isLast: isLast ?? this.isLast,
      );

  @override
  String toString() =>
      'LineDraft[$start,$end) w=${width.toStringAsFixed(1)} "$text"';
}

/// 字形宽度缓存。
///
/// 性能关键：断行需要每个字符的 advance。逐字符 layout 一次 TextPainter 是
/// O(n) 次布局，1 万字会超时；这里按 grapheme cluster 缓存，同一本书里
/// 常用字只有几千个，之后断行退化成纯加法。
class GlyphMetrics {
  GlyphMetrics({required this._style});

  final TextStyle _style;
  final Map<String, double> _cache = <String, double>{};
  final TextPainter _probe =
      TextPainter(textDirection: TextDirection.ltr, maxLines: 1);

  double advanceOf(String cluster) {
    final hit = _cache[cluster];
    if (hit != null) return hit;
    _probe.text = TextSpan(text: cluster, style: _style);
    _probe.layout(maxWidth: double.infinity);
    final w = _probe.width;
    _cache[cluster] = w;
    return w;
  }

  /// 用 TextPainter 实测整行宽度（用于含西文/混排时的复核）。
  double measureLine(String text) {
    _probe.text = TextSpan(text: text, style: _style);
    _probe.layout(maxWidth: double.infinity);
    return _probe.width;
  }

  int get cacheSize => _cache.length;

  void dispose() => _probe.dispose();
}

/// 逐段断行器：贪心填充 + 避头尾 + 行末悬挂 + 西文不拆词。
class LineBreaker {
  LineBreaker({
    required this.metrics,
    this.hangPunctuation = true,
    this.verifyWithTextPainter = true,
  });

  final GlyphMetrics metrics;

  /// 是否启用行末标点悬挂。
  final bool hangPunctuation;

  /// 含西文的行是否用 TextPainter 复核宽度（防 kerning 导致的溢出）。
  final bool verifyWithTextPainter;

  /// 把一个段落断成若干行。
  ///
  /// [firstLineIndent] 首行缩进（中文段落 2 字符），后续行为 0。
  List<LineDraft> breakParagraph(
    String text, {
    required double maxWidth,
    double firstLineIndent = 0,
  }) {
    final result = <LineDraft>[];
    for (final _ in breakParagraphSteps(text,
        maxWidth: maxWidth,
        firstLineIndent: firstLineIndent,
        result: result)) {}
    return result;
  }

  Iterable<void> breakParagraphSteps(String text,
      {required double maxWidth,
      double firstLineIndent = 0,
      required List<LineDraft> result}) sync* {
    final clusters = text.characters.toList(growable: false);
    final n = clusters.length;
    if (n == 0) return;

    // grapheme 索引 → UTF-16 偏移
    final offsets = List<int>.filled(n + 1, 0);
    for (var k = 0; k < n; k++) {
      offsets[k + 1] = offsets[k] + clusters[k].length;
      if (k > 0 && k % 4096 == 0) yield null;
    }

    final out = result;
    var lineStart = 0;
    var width = firstLineIndent;
    var i = 0;
    var lastYield = 0;

    void emit(int end) {
      out.add(_build(
        clusters,
        offsets,
        lineStart,
        end,
        maxWidth,
        firstLineIndent,
        out.isEmpty,
      ));
    }

    while (i < n) {
      if (i - lastYield >= 2048) {
        lastYield = i;
        yield null;
      }
      final c = clusters[i];
      final w = metrics.advanceOf(c);

      if (width + w <= maxWidth) {
        width += w;
        i++;
        continue;
      }

      // —— 溢出：需要在此处断行 ——
      final hangableHere =
          hangPunctuation && width > 0 && Kinsoku.isHangable(c);
      if (hangableHere) {
        // 行末悬挂：标点留在本行并略微出界
        width += w;
        i++;
        emit(i);
        lineStart = i;
        width = 0;
        while (i < n && clusters[i] == ' ') {
          i++;
          lineStart = i;
        }
        continue;
      }

      var breakAt = i;

      // 行首禁则：把下一个字符连同前一个字符一起推下去。
      // 必须先做这一步，后面两条规则只会把「开括号/西文字符」往下拉，
      // 而它们都不在行首禁则里，所以不会把行首禁则重新破坏掉。
      if (Kinsoku.cannotStartLine(clusters[i]) && breakAt > lineStart + 1) {
        breakAt--;
      }

      // 行尾禁则：把不能收尾的字符推到下一行
      while (breakAt > lineStart + 1 &&
          Kinsoku.cannotEndLine(clusters[breakAt - 1])) {
        breakAt--;
      }

      // 西文单词不拆
      while (breakAt > lineStart + 1 &&
          Kinsoku.isWordChar(clusters[breakAt - 1]) &&
          Kinsoku.isWordChar(clusters[breakAt])) {
        breakAt--;
      }

      // 兜底：至少推进一个字符，防止死循环
      if (breakAt <= lineStart) breakAt = i;

      // 含西文的行用 TextPainter 复核宽度（kerning 可能让逐字估算偏小）。
      // 注意：回退必须发生在这里 —— 主循环要用同一个 breakAt 推进 i，
      // 如果留给 _build 去回退，主循环仍按原 breakAt 前进，被回退的字会被跳过。
      if (verifyWithTextPainter) {
        breakAt = _shrinkToFit(
          clusters,
          lineStart,
          breakAt,
          maxWidth,
          firstLineIndent,
          out.isEmpty,
        );
      }

      emit(breakAt);
      lineStart = breakAt;
      i = breakAt;
      width = 0;
      // 行首空白丢弃
      while (i < n && clusters[i] == ' ') {
        i++;
        lineStart = i;
      }
    }

    if (lineStart < n) emit(n);

    if (out.isNotEmpty) out[out.length - 1] = out.last.copyWith(isLast: true);
  }

  /// 含西文的行用 TextPainter 实测，超宽时回退断点（纯 CJK 行逐字 advance 求和已足够准）。
  ///
  /// 只在这里回退：返回值同时用于 emit 与主循环推进，保证不丢字。
  int _shrinkToFit(
    List<String> clusters,
    int start,
    int end,
    double maxWidth,
    double firstLineIndent,
    bool isFirst,
  ) {
    var hasNonCjk = false;
    for (var k = start; k < end; k++) {
      if (!Kinsoku.isCjk(clusters[k])) {
        hasNonCjk = true;
        break;
      }
    }
    if (!hasNonCjk) return end;

    final lineIndent = isFirst ? firstLineIndent : 0.0;
    var e = end;
    var measured = metrics.measureLine(clusters.sublist(start, e).join());
    while (lineIndent + measured > maxWidth + 0.5 && e - start > 1) {
      e--;
      measured = metrics.measureLine(clusters.sublist(start, e).join());
    }
    return e;
  }

  LineDraft _build(
    List<String> clusters,
    List<int> offsets,
    int start,
    int end,
    double maxWidth,
    double indent,
    bool isFirst,
  ) {
    final e = end;
    final lineIndent = isFirst ? indent : 0.0;
    var textWidth = 0.0;
    var needsVerify = false;
    final buffer = StringBuffer();
    for (var k = start; k < e; k++) {
      final c = clusters[k];
      buffer.write(c);
      textWidth += metrics.advanceOf(c);
      if (!Kinsoku.isCjk(c)) needsVerify = true;
    }
    final text = buffer.toString();

    // 含西文时宽度以实测为准（不回退，回退已在 _shrinkToFit 里完成）
    final measuredWidth = needsVerify ? metrics.measureLine(text) : textWidth;

    // 悬挂宽度 = 含缩进后超出右边界的部分
    final total = lineIndent + measuredWidth;
    final hanging = total > maxWidth ? total - maxWidth : 0.0;

    return LineDraft(
      text: text,
      start: offsets[start],
      end: offsets[e],
      width: measuredWidth,
      indent: lineIndent,
      hangingWidth: hanging,
      isFirst: isFirst,
      isLast: false,
    );
  }
}
