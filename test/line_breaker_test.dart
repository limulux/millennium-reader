import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:paper_book_reader/layout/kinsoku.dart';
import 'package:paper_book_reader/layout/line_breaker.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late GlyphMetrics metrics;
  late LineBreaker breaker;

  setUp(() {
    metrics = GlyphMetrics(
      style: const TextStyle(fontSize: 17, height: 1.72),
    );
    breaker = LineBreaker(metrics: metrics);
  });

  const maxWidth = 240.0;
  const text = '这是一段用于测试的中文文本，用来验证断行、避头尾与行末悬挂是否正确。'
      '它包含标点：比如逗号，句号。以及English words和数字12345混排的情况。'
      '（括号）也应当被正确处理，不能出现在行首或行末的禁则位置。';

  test('每行（含缩进）不超过最大宽度，悬挂标点除外', () {
    final lines = breaker.breakParagraph(text, maxWidth: maxWidth);
    expect(lines, isNotEmpty);
    for (final line in lines) {
      final overflow = line.occupiedWidth - maxWidth;
      if (line.hangingWidth > 0) {
        expect(overflow, lessThanOrEqualTo(line.hangingWidth + 0.5),
            reason: '只允许悬挂标点出界: $line');
      } else {
        expect(overflow, lessThanOrEqualTo(0.5), reason: '行超宽: $line');
      }
    }
  });

  test('行首不出现行首禁则字符（单字行除外）', () {
    final lines = breaker.breakParagraph(text, maxWidth: maxWidth);
    for (final line in lines) {
      if (line.text.characters.length <= 1) continue;
      expect(Kinsoku.cannotStartLine(line.text.characters.first), isFalse,
          reason: '行首出现了禁则字符: ${line.text}');
    }
  });

  test('行末不出现行尾禁则字符（单字行除外）', () {
    final lines = breaker.breakParagraph(text, maxWidth: maxWidth);
    for (final line in lines) {
      if (line.text.characters.length <= 1) continue;
      expect(Kinsoku.cannotEndLine(line.text.characters.last), isFalse,
          reason: '行末出现了禁则字符: ${line.text}');
    }
  });

  test('西文单词不被拆开', () {
    final lines = breaker.breakParagraph(text, maxWidth: maxWidth);
    for (var i = 0; i < lines.length - 1; i++) {
      final tail = lines[i].text.characters.last;
      final head = lines[i + 1].text.characters.first;
      final splitting = Kinsoku.isWordChar(tail) && Kinsoku.isWordChar(head);
      expect(splitting, isFalse,
          reason: '单词被拆开: ${lines[i]} | ${lines[i + 1]}');
    }
  });

  test('偏移连续且覆盖全文（行首被丢弃的只可能是空白）', () {
    final lines = breaker.breakParagraph(text, maxWidth: maxWidth);
    expect(lines.first.start, 0);
    expect(lines.last.end, text.length);
    for (var i = 0; i < lines.length - 1; i++) {
      final gap = text.substring(lines[i].end, lines[i + 1].start);
      expect(gap.trim(), isEmpty, reason: '行间丢失了非空白内容: "$gap"');
    }
  });

  test('首行带缩进，后续行不带', () {
    final lines = breaker.breakParagraph(
      text,
      maxWidth: maxWidth,
      firstLineIndent: 34,
    );
    expect(lines.first.indent, 34);
    for (var i = 1; i < lines.length; i++) {
      expect(lines[i].indent, 0);
    }
  });

  test('悬挂标点确实会被留在行末而不是挤到下一行', () {
    // 构造一个刚好让句号溢出的宽度
    final narrow = LineBreaker(metrics: metrics);
    final lines = narrow.breakParagraph('短句。', maxWidth: 40);
    expect(lines.length, 1);
    expect(lines.first.text.endsWith('。'), isTrue);
  });

  test('同一输入两次断行结果完全一致', () {
    final a = breaker.breakParagraph(text, maxWidth: maxWidth);
    final b = breaker.breakParagraph(text, maxWidth: maxWidth);
    expect(a.length, b.length);
    for (var i = 0; i < a.length; i++) {
      expect(a[i].text, b[i].text);
      expect(a[i].start, b[i].start);
      expect(a[i].end, b[i].end);
      expect(a[i].width, b[i].width);
    }
  });

  test('空段落返回空列表', () {
    expect(breaker.breakParagraph('', maxWidth: maxWidth), isEmpty);
  });

  test('相同 TextStyle 的 GlyphMetrics 跨实例共享字形宽度缓存', () {
    const style = TextStyle(fontSize: 23.5, height: 1.5);
    final a = GlyphMetrics(style: style);
    final w = a.advanceOf('测');
    expect(a.cacheSize, 1);

    // 同值样式的新实例直接复用同一张表：不用重新 layout 就知道宽度
    final b = GlyphMetrics(style: const TextStyle(fontSize: 23.5, height: 1.5));
    expect(b.cacheSize, 1);
    expect(b.advanceOf('测'), w);

    // 不同样式是独立的表，不会串用别的字号的宽度
    final c = GlyphMetrics(style: const TextStyle(fontSize: 23.5, height: 1.6));
    expect(c.cacheSize, 0);
  });
}
