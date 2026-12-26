/// 中文标点避头尾规则（行首禁则 / 行尾禁则 / 悬挂标点）。
///
/// 规则集参考 GB/T 15834 与常见排版软件（InDesign「中文排版」默认集），
/// 做了精简：只保留阅读器里真正会出现的符号。
class Kinsoku {
  const Kinsoku._();

  /// 行首禁则：不能出现在行首的字符（多为收尾类标点）。
  static const Set<String> noLineStart = <String>{
    '。',
    '，',
    '、',
    '；',
    '：',
    '？',
    '！',
    '）',
    '］',
    '｝',
    '〕',
    '〉',
    '》',
    '」',
    '』',
    '】',
    '〗',
    '〙',
    '〛',
    '”',
    '’',
    '…',
    '‥',
    '·',
    'ー',
    '々',
    '〻',
    '‐',
    '–',
    '—',
    '〜',
    '～',
    '!',
    '?',
    ')',
    ']',
    '}',
    ',',
    '.',
    ';',
    ':',
    '％',
    '‰',
    '℃',
    '°',
  };

  /// 行尾禁则：不能出现在行末的字符（多为起始类标点）。
  static const Set<String> noLineEnd = <String>{
    '（',
    '［',
    '｛',
    '〔',
    '〈',
    '《',
    '「',
    '『',
    '【',
    '〖',
    '〘',
    '〚',
    '“',
    '‘',
    '(',
    '[',
    '{',
    '￥',
    '＄',
  };

  /// 可悬挂标点：允许超出右边界挂在行末，而不是被挤到下一行。
  ///
  /// 悬挂是「不完美」的重要来源：真实书籍的行末标点确实会略微出界，
  /// 排得完全齐平反而像软件。
  static const Set<String> hangable = <String>{
    '。',
    '，',
    '、',
    '；',
    '：',
    '？',
    '！',
  };

  static bool cannotStartLine(String cluster) => noLineStart.contains(cluster);

  static bool cannotEndLine(String cluster) => noLineEnd.contains(cluster);

  static bool isHangable(String cluster) => hangable.contains(cluster);

  /// 西文单词/数字内部不拆行。
  static bool isWordChar(String cluster) {
    if (cluster.length != 1) return false;
    final c = cluster.codeUnitAt(0);
    return (c >= 0x30 && c <= 0x39) || // 0-9
        (c >= 0x41 && c <= 0x5A) || // A-Z
        (c >= 0x61 && c <= 0x7A) || // a-z
        c == 0x27 || // '
        c == 0x2D; // -
  }

  /// CJK 及全角区段：这些字符宽度固定，不需要 TextPainter 复核。
  static bool isCjk(String cluster) {
    final c = cluster.codeUnitAt(0);
    return c >= 0x2E80;
  }
}
