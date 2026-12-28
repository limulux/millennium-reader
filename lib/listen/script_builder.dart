import 'listen_settings.dart';
import 'script.dart';

/// 常用成对符号（即使还没建规则，也用来跟踪「本句外层包着什么括号」，
/// 方便用户在播放器里点一句话就能自动识别它的特征）。
const List<List<String>> kCommonSymbolPairs = [
  ['（', '）'],
  ['(', ')'],
  ['【', '】'],
  ['「', '」'],
  ['『', '』'],
  ['“', '”'],
  ['‘', '’'],
  ['〔', '〕'],
  ['《', '》'],
  ['〈', '〉'],
  ['[', ']'],
  ['｛', '｝'],
  ['{', '}'],
  ['"', '"'],
];

const String _leftQuoteChars = '“‘「『（(【[《〈{｛〔"';
const String _rightQuoteChars = '”’」』）)】]》〉}｝〕"';

final Set<String> _sentenceEnd = '。！？!?…'.split('').toSet();
final Set<String> _closeChars = _rightQuoteChars.split('').toSet();
final Set<String> _clauseBreak = '，,；;、'.split('').toSet();
final RegExp _hasWordRe = RegExp(r'[\u3400-\u9fffA-Za-z0-9]');
final RegExp _wsRunRe = RegExp(r'\s+');

bool _isWs(String ch) =>
    ch == ' ' || ch == '\t' || ch == '\r' || ch == '\n' || ch == '　' || ch == '\u00a0';

class _PairToken {
  const _PairToken(this.left, this.right);
  final String left;
  final String right;
}

class _Frame {
  const _Frame(this.left, this.right);
  final String left;
  final String right;
}

class _Span {
  const _Span(this.start, this.end, this.lead);
  final int start;
  final int end;
  final int lead; // 第一个非空白字符的下标
}

List<_PairToken> _openTokens(List<FeatureRule> rules) {
  final map = <String, String>{};
  for (final p in kCommonSymbolPairs) {
    map[p[0]] = p[1];
  }
  // 用户自定义的左符号优先于同名常见符号的右符号
  for (final r in rules) {
    if (r.enabled && r.left.isNotEmpty && r.right.isNotEmpty) {
      map[r.left] = r.right;
    }
  }
  final list = [
    for (final e in map.entries) _PairToken(e.key, e.value),
  ]..sort((a, b) => b.left.length.compareTo(a.left.length));
  return list;
}

/// 纯 Dart 特征剧本构建器：只按分句标点切句，再按用户的特征规则指派说话人。
///
/// - 不猜人名、不自动建角色；未命中任何规则的句子归旁白。
/// - 括号配对状态跟踪：一对括号包住多句时，括号闭合前的每一句都继承该外层括号。
/// - 规则优先级：嵌套括号内层优先；同一层内按 [ListenSettings.rules] 列表顺序先者胜。
/// - 每句的 [ScriptSegment.start] 只由原文分句决定，改规则不会让 key 或位置漂移。
ScriptBook buildFeatureScript(List<String> chapters, ListenSettings settings) {
  final roles = <ListenRole>[
    for (var i = 0; i < settings.roles.length; i++)
      if (settings.roles[i].id != narratorId)
        settings.roles[i].copyWith(order: i),
  ];
  final validRoleIds = {
    narratorId,
    for (final r in roles) r.id,
  };
  final rules = settings.rules;
  final tokens = _openTokens(rules);

  final outChapters = <ScriptChapter>[];
  var totalSegments = 0;
  var totalDialogue = 0;

  for (var ci = 0; ci < chapters.length; ci++) {
    final text = chapters[ci];
    final spans = _chapterSpans(text);
    final baseStacks = _stacksAtSpanLeads(text, spans, tokens);
    final segs = <ScriptSegment>[];

    for (var si = 0; si < spans.length; si++) {
      final sp = spans[si];
      final rawSlice = text.substring(sp.start, sp.end);
      final rawTrim = rawSlice.trim();
      final innerStripped = _stripOuterDelims(rawTrim);

      // 有效括号栈：外层扫描栈 + 本句自身开头的左括号（若尚未在栈顶）
      final effStack = List<_Frame>.from(baseStacks[si]);
      for (final t in tokens) {
        if (rawTrim.startsWith(t.left) &&
            effStack.every((f) => f.left != t.left)) {
          effStack.add(_Frame(t.left, t.right));
          break;
        }
      }

      FeatureRule? bestRule;
      var bestScore = -1;
      for (final rule in rules) {
        if (!rule.enabled ||
            rule.left.isEmpty ||
            !validRoleIds.contains(rule.roleId)) {
          continue;
        }
        var score = -1;
        if (rule.isPrefix) {
          if (rawTrim.startsWith(rule.left) ||
              innerStripped.startsWith(rule.left)) {
            score = 10000 + effStack.length;
          }
        } else {
          for (var d = effStack.length - 1; d >= 0; d--) {
            if (effStack[d].left == rule.left &&
                effStack[d].right == rule.right) {
              score = 10000 + (d + 1);
              break;
            }
          }
          if (score < 0 &&
              rawTrim.startsWith(rule.left) &&
              rawTrim.length > rule.left.length &&
              rawTrim.indexOf(rule.right, rule.left.length) > 0) {
            score = 1000;
          }
        }
        // 严格大于才替换：同分时保留列表里排在前面的规则
        if (score > bestScore) {
          bestScore = score;
          bestRule = rule;
        }
      }

      String spokenSource = rawTrim;
      String encLeft = '';
      String encRight = '';
      if (bestRule == null) {
        if (effStack.isNotEmpty) {
          encLeft = effStack.last.left;
          encRight = effStack.last.right;
        }
      } else if (bestRule.isPrefix) {
        if (rawTrim.startsWith(bestRule.left)) {
          spokenSource = rawTrim.substring(bestRule.left.length);
        } else if (innerStripped.startsWith(bestRule.left)) {
          spokenSource = innerStripped.substring(bestRule.left.length);
        } else {
          spokenSource = rawTrim;
        }
        if (effStack.isNotEmpty) {
          encLeft = effStack.last.left;
          encRight = effStack.last.right;
        }
      } else {
        encLeft = bestRule.left;
        encRight = bestRule.right;
        spokenSource = rawTrim;
        if (spokenSource.startsWith(bestRule.left)) {
          spokenSource = spokenSource.substring(bestRule.left.length);
        }
        if (spokenSource.endsWith(bestRule.right)) {
          spokenSource =
              spokenSource.substring(0, spokenSource.length - bestRule.right.length);
        }
      }

      final spoken = _cleanSpoken(spokenSource);
      if (spoken.isEmpty) continue;
      final speaker = bestRule?.roleId ?? narratorId;
      if (speaker != narratorId) totalDialogue++;
      segs.add(ScriptSegment(
        chapter: ci,
        start: sp.start,
        end: sp.end,
        text: spoken,
        rawText: rawTrim,
        speakerId: speaker,
        enclosingLeft: encLeft,
        enclosingRight: encRight,
        matchedRuleId: bestRule?.id,
      ));
    }

    totalSegments += segs.length;
    outChapters.add(ScriptChapter(index: ci, segments: segs));
  }

  return ScriptBook(
    chapters: outChapters,
    roles: roles,
    dialogueCount: totalDialogue,
    segmentCount: totalSegments,
  );
}

/// 估算某条候选规则（left/right）在全书能圈出多少句（只计算这条规则自己命中
/// 的句数，用于编辑弹窗的「本书约有 X 句这种特征」预览）。
int countFeatureMatches(List<String> chapters, String left, String right) {
  if (left.trim().isEmpty) return 0;
  const probeId = '__feature_probe__';
  final probe = ListenSettings(
    rules: [FeatureRule(id: probeId, left: left.trim(), right: right, roleId: narratorId)],
  );
  final book = buildFeatureScript(chapters, probe);
  var n = 0;
  for (final ch in book.chapters) {
    for (final s in ch.segments) {
      if (s.matchedRuleId == probeId) n++;
    }
  }
  return n;
}

class FeatureSuggestion {
  const FeatureSuggestion({required this.left, required this.right});
  final String left;
  final String right;
}

/// 为播放器里点中的那句话自动建议特征：
/// 已命中规则用原规则的符号；在括号内用外层括号；含冒号前缀时用「xxx：」；否则留空让用户点选。
FeatureSuggestion suggestFeatureForSegment(
    ScriptSegment seg, List<FeatureRule> rules) {
  final rid = seg.matchedRuleId;
  if (rid != null) {
    for (final r in rules) {
      if (r.id == rid) return FeatureSuggestion(left: r.left, right: r.right);
    }
  }
  if (seg.enclosingLeft.isNotEmpty && seg.enclosingRight.isNotEmpty) {
    return FeatureSuggestion(left: seg.enclosingLeft, right: seg.enclosingRight);
  }
  final raw = seg.rawText.trim();
  for (var i = 0; i < raw.length && i < 10; i++) {
    if (raw[i] == '：' || raw[i] == ':') {
      return FeatureSuggestion(left: raw.substring(0, i + 1), right: '');
    }
  }
  return const FeatureSuggestion(left: '', right: '');
}

/// 从用户在正文里框选的一段文字中提取首尾特征。
FeatureSuggestion extractFeatureFromSelection(String selected) {
  final s = selected.replaceAll(_wsRunRe, ' ').trim();
  if (s.isEmpty) return const FeatureSuggestion(left: '', right: '');
  for (final p in kCommonSymbolPairs) {
    final l = p[0], r = p[1];
    if (s.length >= l.length + 1 &&
        s.startsWith(l) &&
        s.indexOf(r, l.length) > l.length) {
      return FeatureSuggestion(left: l, right: r);
    }
  }
  // 自定义括号符号对：首字符是开括号类符号、尾字符是闭括号类符号
  if (s.length >= 2 &&
      _leftQuoteChars.contains(s[0]) &&
      _rightQuoteChars.contains(s[s.length - 1])) {
    return FeatureSuggestion(left: s[0], right: s[s.length - 1]);
  }
  for (var i = 0; i < s.length && i < 10; i++) {
    if (s[i] == '：' || s[i] == ':') {
      return FeatureSuggestion(left: s.substring(0, i + 1), right: '');
    }
  }
  return const FeatureSuggestion(left: '', right: '');
}

// ---------------------------------------------------------------------------
// 内部扫描工具
// ---------------------------------------------------------------------------

List<_Span> _chapterSpans(String text) {
  final spans = <_Span>[];
  final n = text.length;
  var paraStart = 0;
  while (paraStart <= n) {
    var paraEnd = text.indexOf('\n', paraStart);
    if (paraEnd < 0) paraEnd = n;
    var realEnd = paraEnd;
    if (realEnd > paraStart && text[realEnd - 1] == '\r') realEnd--;

    var start = paraStart;
    while (start < realEnd && _isWs(text[start])) {
      start++;
    }
    var i = start;
    while (i < realEnd && start < realEnd) {
      final c = text[i];
      if (_sentenceEnd.contains(c)) {
        var j = i + 1;
        while (j < realEnd &&
            (_sentenceEnd.contains(text[j]) ||
                _closeChars.contains(text[j]))) {
          j++;
        }
        _addSpan(text, start, j, spans);
        start = j;
        while (start < realEnd && _isWs(text[start])) {
          start++;
        }
        i = start;
        continue;
      }
      if (i - start + 1 >= 44 && _clauseBreak.contains(c)) {
        _addSpan(text, start, i + 1, spans);
        start = i + 1;
        while (start < realEnd && _isWs(text[start])) {
          start++;
        }
        i = start;
        continue;
      }
      i++;
    }
    if (start < realEnd) {
      _addSpan(text, start, realEnd, spans);
    }

    if (paraEnd >= n) break;
    paraStart = paraEnd + 1;
  }
  return spans;
}

void _addSpan(String text, int s, int e, List<_Span> out) {
  var end = e;
  while (end > s && _isWs(text[end - 1])) {
    end--;
  }
  if (end <= s) return;
  final slice = text.substring(s, end);
  if (!_hasWordRe.hasMatch(slice)) return;
  out.add(_Span(s, end, s));
}

List<List<_Frame>> _stacksAtSpanLeads(
    String text, List<_Span> spans, List<_PairToken> tokens) {
  final result = List<List<_Frame>>.filled(spans.length, const [], growable: false);
  if (spans.isEmpty) return result;
  // 非括号位置占 99% 以上：先按「首码元」过滤，只有可能是括号开头时才逐个
  // startsWith。原来每个字符都要对 tokens 里十几个符号各 startsWith 一遍。
  final openFirstUnits = <int>{
    for (final t in tokens)
      if (t.left.isNotEmpty) t.left.codeUnitAt(0),
  };
  final stack = <_Frame>[];
  var si = 0;
  final n = text.length;
  var i = 0;
  while (i < n && si < spans.length) {
    // 段落结束清空括号栈，避免一个漏写闭合符号污染后面整本书。
    if (text.codeUnitAt(i) == 0x0A) {
      stack.clear();
      i++;
      continue;
    }
    while (si < spans.length && spans[si].lead <= i) {
      result[si] = List<_Frame>.from(stack);
      si++;
    }
    if (i >= n) break;
    // 1. 先看栈顶括号是否在这里闭合
    if (stack.isNotEmpty) {
      final top = stack.last;
      if (top.right.isNotEmpty && text.startsWith(top.right, i)) {
        stack.removeLast();
        i += top.right.length;
        continue;
      }
    }
    // 2. 再看是否有开括号（单双引号 " 对称：栈顶已是 " 时上面第 1 步已闭合）
    var matchedOpen = false;
    if (openFirstUnits.contains(text.codeUnitAt(i))) {
      for (final t in tokens) {
        if (text.startsWith(t.left, i)) {
          stack.add(_Frame(t.left, t.right));
          i += t.left.length;
          matchedOpen = true;
          break;
        }
      }
    }
    if (!matchedOpen) i++;
  }
  while (si < spans.length) {
    result[si] = List<_Frame>.from(stack);
    si++;
  }
  return result;
}

String _stripOuterDelims(String raw) {
  var s = raw.trim();
  var changed = true;
  while (changed && s.isNotEmpty) {
    changed = false;
    if (_leftQuoteChars.contains(s[0])) {
      s = s.substring(1).trimLeft();
      changed = true;
    }
    if (s.isNotEmpty && _rightQuoteChars.contains(s[s.length - 1])) {
      s = s.substring(0, s.length - 1).trimRight();
      changed = true;
    }
  }
  return s;
}

String _cleanSpoken(String raw) {
  var s = raw.trim();
  while (s.isNotEmpty && _leftQuoteChars.contains(s[0])) {
    s = s.substring(1).trimLeft();
  }
  while (s.isNotEmpty && _rightQuoteChars.contains(s[s.length - 1])) {
    s = s.substring(0, s.length - 1).trimRight();
  }
  s = s.replaceAll(_wsRunRe, ' ').trim();
  if (s.isEmpty || !_hasWordRe.hasMatch(s)) return '';
  return s;
}
