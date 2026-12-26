import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../models/book_data.dart';
import '../randomness/seeded_rng.dart';
import '../theme/shelf_theme.dart';

part 'spine_title_parse.dart';

/// 书脊标题解析结果：系列纯名字 + 卷号 + 书脊显示用短标签。
@immutable
class SpineTitle {
  const SpineTitle(this.title, this.volume,
      {this.displayTitle, this.part, this.partLabel});

  /// 系列纯名字：只保留汉字、字母、数字，不含「第X部」与冒号后副标题。
  /// 同系列同色、自然排序都以它为准。
  final String title;

  /// 卷 / 册 / 部序号（从 1 开始）；「上册/中册/下册」依次为 1/2/3。
  final int? volume;

  /// 书脊实际显示的完整名字：保留「第X部 + 部名」（如「小书痴的下克上 第一部 士兵的女儿」）。
  /// 与 [title] 相同时为 null，显示时退回 [title]。
  final String? displayTitle;

  /// 「第X部」的序号；同系列内先按部、再按卷排序。
  final int? part;

  /// 「第X部」的统一中文标签（如 第2部 / 第贰部 / 第II部 / ② → 第二部）；
  /// 没有部号则为 null。
  final String? partLabel;

  /// 书脊排版用的完整名字（含「第几部」）。
  String get spineName =>
      (displayTitle == null || displayTitle!.isEmpty) ? title : displayTitle!;

  /// 书脊上实际排版的短标签：最多约 10 个字（空格不算），不需要显示完整。
  ///
  /// - 有部号（显式「第X部」，或裸数字 / 罗马 / 圈号 / 括号数字等，统一
  ///   规范成「第N部」）时优先保留它：`小书痴的下克上 第一部`（约 10 字 + 空格）。
  ///   主书名太长就截短主书名，部号始终可见、不会被拆到另一列。
  /// - 没有部号时截到 10 字，被截断时末尾留一个空格（留白，不画省略号）。
  String spineLabel({int maxChars = 10}) {
    final key = (this, maxChars);
    final hit = _spineLabelCache[key];
    if (hit != null) return hit;
    final label = _computeSpineLabel(maxChars);
    if (_spineLabelCache.length >= _spineLabelCacheLimit) {
      _spineLabelCache.clear();
    }
    _spineLabelCache[key] = label;
    return label;
  }

  String _computeSpineLabel(int maxChars) {
    final part = (partLabel ?? '').replaceAll(RegExp(r'\s+'), '');
    if (part.isNotEmpty) {
      final budget = math.max(1, maxChars - part.characters.length);
      final main = _takeLeadingCharacters(title, budget);
      // 书名本身只有部号（如「第2部 第3卷」→ title「第二部」）时不要再叠一遍。
      if (main.isEmpty || main == part) return part;
      return '$main $part';
    }
    final taken = _takeLeadingCharacters(title, maxChars);
    if (taken.characters.length < title.characters.length) return '$taken ';
    return taken;
  }

  @override
  bool operator ==(Object other) =>
      other is SpineTitle &&
      other.title == title &&
      other.volume == volume &&
      other.displayTitle == displayTitle &&
      other.part == part &&
      other.partLabel == partLabel;

  @override
  int get hashCode =>
      Object.hash(title, volume, displayTitle, part, partLabel);

  @override
  String toString() => 'SpineTitle($title, $volume'
      '${displayTitle == null ? '' : ', display: $displayTitle'}'
      '${part == null ? '' : ', part: $part'}'
      '${partLabel == null ? '' : ', partLabel: $partLabel'})';
}

/// [SpineTitle.spineLabel] 的缓存：同一本书每次 build / paint 都会问一遍
/// 短标签（取字素、去空格、拼「第X部」），结果只由 `SpineTitle` 的值与
/// `maxChars` 决定，缓存起来省掉重复的 `characters` 遍历与小写正则。
///
/// 上限 1024 条（远超普通书架的书籍数），超限整表清空，不会无限增长。
final Map<(SpineTitle, int), String> _spineLabelCache =
    <(SpineTitle, int), String>{};
const int _spineLabelCacheLimit = 1024;

/// 取前 [max] 个字素；若正好截在英文单词中间，退回到上一个空格（保留整词）。
String _takeLeadingCharacters(String s, int max) {
  final graphemes = s.characters;
  if (graphemes.length <= max) return s;
  var out = graphemes.take(max).toString();
  // 英文标题：别把单词拦腰截断（CJK 没空格，不受影响）。
  if (out.contains(' ')) {
    final next = graphemes.skip(max).first;
    if (next.trim().isNotEmpty) {
      final lastSpace = out.lastIndexOf(' ');
      if (lastSpace > 0) out = out.substring(0, lastSpace);
    }
  }
  return out.replaceAll(RegExp(r'\s+$'), '');
}

// ───────────────────────── 字符折叠 ─────────────────────────

/// 全角数字/字母 → 半角，全角空格 → 空格。
String foldWidth(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    if (r >= 0xFF10 && r <= 0xFF19) {
      b.writeCharCode(r - 0xFF10 + 0x30);
    } else if (r >= 0xFF21 && r <= 0xFF3A) {
      b.writeCharCode(r - 0xFF21 + 0x41);
    } else if (r >= 0xFF41 && r <= 0xFF5A) {
      b.writeCharCode(r - 0xFF41 + 0x61);
    } else if (r == 0x3000) {
      b.write(' ');
    } else {
      b.writeCharCode(r);
    }
  }
  return b.toString();
}

bool _isCjk(int r) =>
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0xF900 && r <= 0xFAFF);

bool _isAsciiAlnum(int r) =>
    (r >= 0x30 && r <= 0x39) ||
    (r >= 0x41 && r <= 0x5A) ||
    (r >= 0x61 && r <= 0x7A);

/// 纯名字：只留下汉字、拉丁字母、数字；去掉标点、符号与副标题符号。
///
/// 英文书名保留单词间的单个空格（"The Great Gatsby"），供书脊横排换行用；
/// 连续空格归一成一个，首尾空格丢弃。
String sanitizeSpineName(String s) {
  final b = StringBuffer();
  var pendingSpace = false;
  for (final r in foldWidth(s).runes) {
    if (_isCjk(r) || _isAsciiAlnum(r)) {
      if (pendingSpace && b.isNotEmpty) {
        b.write(' ');
        pendingSpace = false;
      }
      b.writeCharCode(r);
    } else if (r == 0x20) {
      if (b.isNotEmpty) pendingSpace = true;
    }
  }
  return b.toString();
}

/// 解析前先剥掉不参与排版的符号与标签：「【完结】」「（精校版）」「（作者：xx）」
/// 以及首尾的 !！?？。.，,、；;：:·—~ 等。只留字与数字，数字规则才看得见
/// 「1」「IV」「贰」是部号，不会因尾巴挂了符号而漏掉。
String stripSpineDecorations(String s) {
  var out = s;
  final bracket =
      RegExp(r'[【\[［(（{｛][^】\]］)）}｝]*[】\]］)）}｝]');
  final keep = RegExp(
      '[0-9０-９]|[$_cnNumChars]|[$_romanChars]|[上中下]|[部卷册冊篇集]');
  var prev = '';
  while (out != prev) {
    prev = out;
    out = out.replaceAllMapped(bracket, (m) {
      final inner = m.group(0)!;
      // 「（全十二册）」是整套册数，不是这一本的卷号：整段丢掉。
      if (RegExp(r'^[【\[［(（{｛]\s*[全共]').hasMatch(inner)) return ' ';
      return keep.hasMatch(inner) ? inner : ' ';
    });
    out = out
        .replaceAll(RegExp(r'^[\s!！?？。.,，、;；:：~～\-—_·•|/\\]+'), '')
        .replaceAll(RegExp(r'[\s!！?？。.,，、;；:：~～\-—_·•|/\\]+$'), '')
        .trim();
  }
  return out;
}

/// 书名是否「纯拉丁」——只含拉丁字母/数字、不含任何汉字。
///
/// 只要混进一个汉字（如「龙族IV」「S级怪物」），就按中文竖排处理，
/// 避免把中文错放进英文横排分支里被横写甚至裁掉。纯英文书名才横排。
bool isLatinTitle(String title) {
  if (title.isEmpty) return false;
  var latin = 0, cjk = 0;
  for (final r in title.runes) {
    if (_isAsciiAlnum(r)) {
      latin++;
    } else if (_isCjk(r)) {
      cjk++;
    }
  }
  return latin > 0 && cjk == 0;
}

// ───────────────────────── 数字解析 ─────────────────────────

const Map<String, int> _cnDigits = <String, int>{
  '零': 0, '〇': 0, '○': 0, '一': 1, '壹': 1, '二': 2, '贰': 2, '两': 2, '兩': 2,
  '貳': 2, '三': 3, '叁': 3, '參': 3, '四': 4, '肆': 4, '五': 5, '伍': 5, '六': 6,
  '陆': 6, '陸': 6,
  '七': 7, '柒': 7, '八': 8, '捌': 8, '九': 9, '玖': 9,
};

const Map<String, int> _cnUnits = <String, int>{
  '十': 10, '拾': 10, '百': 100, '佰': 100, '千': 1000, '仟': 1000,
};

const String _cnNumChars =
    '零〇○一二两兩三四五六七八九十百千万萬億亿壹贰貳叁參肆伍陆陸柒捌玖拾佰仟廿卅';

/// 中文数字 → 整数：支持「一二三」「壹贰叁」「十二」「一百零五」「两千」等。
int? parseChineseNumber(String s) {
  if (s.isEmpty) return null;
  var total = 0;
  var section = 0;
  var number = 0;
  var sawAny = false;
  var lastDigit = -1;
  for (final r in s.runes) {
    final ch = String.fromCharCode(r);
    final d = _cnDigits[ch];
    if (d != null) {
      // 两个非零数字直接相邻（「三三」）不是合法数字；「零」可作占位（一百零五）
      if (lastDigit > 0) return null;
      lastDigit = d;
      number = d;
      sawAny = true;
      continue;
    }
    lastDigit = -1;
    if (ch == '廿') {
      section += 20;
      number = 0;
      sawAny = true;
      continue;
    }
    if (ch == '卅') {
      section += 30;
      number = 0;
      sawAny = true;
      continue;
    }
    final unit = _cnUnits[ch];
    if (unit != null) {
      // 开头的「十」表示 10（十二 = 12）
      if (number == 0 && unit == 10) number = 1;
      section += number * unit;
      number = 0;
      sawAny = true;
      continue;
    }
    if (ch == '万' || ch == '萬') {
      section += number;
      number = 0;
      total += (section == 0 ? 1 : section) * 10000;
      section = 0;
      sawAny = true;
      continue;
    }
    if (ch == '亿' || ch == '億') {
      section += number;
      number = 0;
      total += (section == 0 ? 1 : section) * 100000000;
      section = 0;
      sawAny = true;
      continue;
    }
    return null;
  }
  if (!sawAny) return null;
  return total + section + number;
}

/// 中文小写数字格式化：1→一、10→十、11→十一、20→二十、105→一百零五、
/// 1005→一千零五。用来把各种数字写法的部号统一成「第N部」。
///
/// 支持 1..9999；超出范围或非正数时退回阿拉伯数字（不抛异常）。
String chineseNumeral(int n) {
  if (n == 0) return '零';
  if (n < 0 || n > 9999) return '$n';
  const digits = <String>['零', '一', '二', '三', '四', '五', '六', '七', '八', '九'];
  const units = <String>['', '十', '百', '千'];
  final s = n.toString();
  final b = StringBuffer();
  var pendingZero = false;
  for (var i = 0; i < s.length; i++) {
    final d = s.codeUnitAt(i) - 0x30;
    final pos = s.length - 1 - i;
    if (d == 0) {
      if (b.isNotEmpty) pendingZero = true;
      continue;
    }
    if (pendingZero) {
      b.write('零');
      pendingZero = false;
    }
    // 10~19 读作「十、十一…」，不写成「一十」。
    if (pos == 1 && d == 1 && b.isEmpty) {
      b.write('十');
    } else {
      b.write(digits[d]);
      b.write(units[pos]);
    }
  }
  return b.toString();
}

/// 「第N部」的中文规范标签：2→第二部、12→第十二部、105→第一百零五部。
///
/// 不管书名里写的是 2 / 贰 / II / Ⅱ / ② / （2），书脊上都统一显示成这个。
String chinesePartLabel(int n) => '第${chineseNumeral(n)}部';

const Map<String, int> _romanValues = <String, int>{
  'I': 1, 'V': 5, 'X': 10, 'L': 50, 'C': 100, 'D': 500, 'M': 1000,
};

/// Unicode 罗马数字单字符 → 等价的 ASCII 写法（Ⅰ→I、Ⅳ→IV、Ⅻ→XII…）。
const Map<int, String> _unicodeRoman = <int, String>{
  0x2160: 'I', 0x2161: 'II', 0x2162: 'III', 0x2163: 'IV', 0x2164: 'V',
  0x2165: 'VI', 0x2166: 'VII', 0x2167: 'VIII', 0x2168: 'IX', 0x2169: 'X',
  0x216A: 'XI', 0x216B: 'XII', 0x216C: 'L', 0x216D: 'C', 0x216E: 'D',
  0x216F: 'M',
  0x2170: 'I', 0x2171: 'II', 0x2172: 'III', 0x2173: 'IV', 0x2174: 'V',
  0x2175: 'VI', 0x2176: 'VII', 0x2177: 'VIII', 0x2178: 'IX', 0x2179: 'X',
  0x217A: 'XI', 0x217B: 'XII', 0x217C: 'L', 0x217D: 'C', 0x217E: 'D',
  0x217F: 'M',
};

/// 罗马数字字符集：ASCII 大小写 + Unicode 罗马数字（ⅠⅡⅢⅣ…Ⅻ、ⅬⅭⅮⅯ 及小写）。
const String _romanChars =
    'IVXLCDMivxlcdmⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅪⅫⅬⅭⅮⅯⅰⅱⅲⅳⅴⅵⅶⅷⅸⅹⅺⅻⅼⅽⅾⅿ';

/// 末尾裸罗马数字只收大写（保有小写字母英文单词不受影响，如 "Mix"）。
const String _romanUpperChars = 'IVXLCDMⅠⅡⅢⅣⅤⅥⅦⅧⅨⅩⅪⅫⅬⅭⅮⅯ';

/// 中文大写数字（含「零」作占位）：紧贴书名也基本不会撞普通词。
const String _cnUpperChars = '零壹贰貳叁參肆伍陆陸柒捌玖拾佰仟';

/// 圈号数字范围：①-⑳、⑴-⒇、⒈-⒛。
const String _circledRanges = '\u2460-\u2473\u2474-\u2487\u2488-\u249b';

final RegExp _romanPattern =
    RegExp(r'^M{0,3}(CM|CD|D?C{0,3})(XC|XL|L?X{0,3})(IX|IV|V?I{0,3})$');

/// 罗马数字 → 整数：只接受严格写法（I、II、IV、XIII、XL…），
/// 同时支持 Unicode 罗马数字（Ⅰ、Ⅱ、Ⅳ、Ⅻ…）。
int? parseRomanNumeral(String s) {
  final b = StringBuffer();
  for (final r in s.runes) {
    b.write(_unicodeRoman[r] ?? String.fromCharCode(r));
  }
  final t = b.toString().toUpperCase();
  if (t.isEmpty || !_romanPattern.hasMatch(t)) return null;
  var total = 0;
  for (var i = 0; i < t.length; i++) {
    final v = _romanValues[t[i]]!;
    final next = i + 1 < t.length ? _romanValues[t[i + 1]]! : 0;
    total += v < next ? -v : v;
  }
  return total == 0 ? null : total;
}

int? _circledNumber(int r) {
  if (r >= 0x2460 && r <= 0x2473) return r - 0x2460 + 1; // ①-⑳
  if (r >= 0x2474 && r <= 0x2487) return r - 0x2474 + 1; // ⑴-⒇
  if (r >= 0x2488 && r <= 0x249B) return r - 0x2488 + 1; // ⒈-⒛
  return null;
}

/// 任意“数字写法” → 正整数：阿拉伯（全角已折叠）、中文小写 / 大写、
/// 罗马（ASCII / Unicode）、圈号 ①-⑳ / ⑴-⒇ / ⒈-⒛。失败返回 null。
int? _readNumeralToken(String raw) {
  final t = raw.trim();
  if (t.isEmpty) return null;
  final digits = int.tryParse(t);
  if (digits != null) return digits > 0 ? digits : null;
  final cn = parseChineseNumber(t);
  if (cn != null) return cn > 0 ? cn : null;
  final roman = parseRomanNumeral(t);
  if (roman != null) return roman;
  if (t.runes.length == 1) return _circledNumber(t.runes.first);
  return null;
}

int? _readVolumeToken(String raw) {
  final t = raw.trim();
  final n = _readNumeralToken(t);
  if (n != null) return n;
  return switch (t) {
    '上' => 1,
    '中' => 2,
    '下' => 3,
    _ => null,
  };
}

// ───────────────────────── 书名解析 ─────────────────────────

final RegExp _volBracket = RegExp(
    '[（(]\\s*(?:第\\s*)?([0-9]+|[$_cnNumChars]+|[$_romanChars]+|[$_circledRanges]|[上中下])\\s*([卷册冊部篇集])?\\s*[）)]');
final RegExp _volDiStrong = RegExp(
    '第\\s*([0-9]+|[$_cnNumChars]+)\\s*[卷册冊篇集]');
final RegExp _volDiWeak = RegExp(
    '第\\s*([0-9]+|[$_cnNumChars]+)\\s*部');
/// 显式「第X部」：X 可以是阿拉伯 / 中文小写大写 / 罗马（含 Unicode）/ 圈号。
final RegExp _explicitPart = RegExp(
    '第\\s*([0-9]+|[$_cnNumChars]+|[$_romanChars]+|[$_circledRanges])\\s*部');
final RegExp _volJuan = RegExp(
    '(?:卷|巻)\\s*之?\\s*([0-9]+|[$_cnNumChars]+)');
final RegExp _volArabic = RegExp(
    '(?:vol\\.?|volume)\\s*([0-9]+)',
    caseSensitive: false);
final RegExp _volSide = RegExp('[（(]?\\s*([上中下])\\s*[册冊部卷篇]');
// 末尾裸罗马数字：前面可以是开头 / 空格等分隔符，也可以紧贴汉字（三体II、龙族Ⅳ）。
// group1 = 紧贴的汉字（没匹配到为 null），group2 = 罗马数字。
final RegExp _volTailRoman =
    RegExp('(?:^|[\\s\\-_—·（(]+|([\\u4e00-\\u9fff]))([$_romanUpperChars]{1,6})\\s*[)）]?\\s*\$');
final RegExp _volTailParen =
    RegExp(r'[（(]\s*([0-9]{1,3})\s*[）)]\s*$');

/// 数字前面紧跟着卷 / 册 / 部 / 第 / Vol 等单位词：说明它已被更明确的单位占用。
final RegExp _volumeUnitTail =
    RegExp(r'(?:卷|巻|册|冊|集|篇|部|第|vol\.?|volume)\s*$', caseSensitive: false);

/// 尾部是否正好是一个显式「第X部」。用于区分「第12卷」后不该再收裸数字，
/// 与「第二部 3」里跟在部号后的数字其实是这一部的卷号。
final RegExp _partUnitTail = RegExp(
    '第\\s*(?:[0-9]+|[$_cnNumChars]+|[$_romanChars]+|[$_circledRanges]+)\\s*部\\s*\$');

/// 独立数字后面跟着这些词时，它不是卷号（「3 个故事」「50 周年」…）。
final RegExp _nonVolumeSuffix = RegExp(
    r'^(?:周年|年代|世纪|年|版|页|頁|万字|字|%|％|元|岁|歲|天|日|月|周|次|遍|个|個|种|種|条|條|句|本|张|張|幅|层|層|号|號|期|届|屆|楼|樓|米|公里|分|秒|小时|分鐘|分钟)');

bool _endsWithVolumeUnit(String before) =>
    _volumeUnitTail.hasMatch(before.trimRight());

/// 夹在主书名与副题之间的独立数字部号：
/// `小书痴的下克上 1 士兵的女儿` / `… 1、士兵的女儿` / `… Ⅰ 士兵的女儿`
/// / `… 十二 士兵的女儿`。只认前后不粘 ASCII 字母数字的独立 token；
/// 中文数字还须有空格或标点隔开（避免“万历十五年”这类词内数字）。
/// 返回 (部号, 主书名, 部名/副题)；找不到返回 null。
({int part, String head, String tail})? _findMiddlePart(String s) {
  final tokenRe =
      RegExp('[0-9]+|[$_romanUpperChars]+|[$_cnNumChars]+');
  for (final m in tokenRe.allMatches(s)) {
    final tok = m.group(0)!;
    final start = m.start, end = m.end;
    if (start == 0 || end >= s.length) continue;
    final beforeCode = s.codeUnitAt(start - 1);
    final afterCode = s.codeUnitAt(end);
    if (_isAsciiAlnum(beforeCode) || _isAsciiAlnum(afterCode)) continue;
    final rawBefore = s.substring(0, start);
    final rawAfter = s.substring(end);
    if (rawAfter.startsWith('.')) continue;
    if (RegExp('^[$_cnNumChars]+\$').hasMatch(tok)) {
      // 中文数字必须跟前后的汉字隔开，否则只是词里的一个字（八部、十五年…）。
      bool isDelim(int code) =>
          !_isCjk(code) && !_isAsciiAlnum(code);
      if (!isDelim(beforeCode) || !isDelim(afterCode)) continue;
    }
    var prefix = rawBefore.trimRight();
    if (prefix.isEmpty) continue;
    // 「第1 士兵的女儿」：数字前只有“第”也算部号，把头部的“第”去掉。
    if (prefix.endsWith('第')) {
      prefix = prefix.substring(0, prefix.length - 1).trimRight();
    }
    if (prefix.isEmpty || _endsWithVolumeUnit(prefix)) continue;
    if (sanitizeSpineName(prefix).characters.length < 2) continue;
    final afterTrim = rawAfter.trimLeft();
    // 后面接 卷/册/篇/集/部/章…：是更明确的单位写法，不抢。
    if (RegExp(r'^[卷冊册篇集部第章回节節]').hasMatch(afterTrim)) continue;
    // 「50周年纪念版」这类数字不是部号。
    if (RegExp(r'^(?:周年|年代|世纪|年|版|页|頁|万字|字|%|％|元|岁|歲|天|日|月|周|次|遍|个|個|种|種|条|條|句|本|张|張|幅|层|層|号|號|期|届|屆|楼|樓|米|公里|分|秒|小时|分鐘|分钟)')
        .hasMatch(afterTrim)) {
      continue;
    }
    int? value;
    if (RegExp(r'^[0-9]+$').hasMatch(tok)) {
      value = int.tryParse(tok);
    } else if (RegExp('^[$_romanUpperChars]+\$').hasMatch(tok)) {
      value = parseRomanNumeral(tok);
      if (value != null && value > 99) continue;
    } else {
      value = parseChineseNumber(tok);
    }
    if (value == null || value < 1 || value > 999) continue;
    return (part: value, head: prefix, tail: afterTrim);
  }
  return null;
}

/// 从原始书名 / 文件名里解析出「纯名字 + 卷号」。
///
/// 覆盖网文常见的命名：`《书名》作者：XX【完结】`、`书名（精校版）`、
/// `书名 第12卷`、`书名（第3卷）`、`书名 卷十二`、`书名 III`、
/// `书名 上册`、`书名（2）` 等。
SpineTitle parseSpineTitle(String rawTitle) {
  final hit = _spineTitleCache[rawTitle];
  if (hit != null) return hit;
  final parsed = _parseSpineTitle(rawTitle);
  if (_spineTitleCache.length >= _spineTitleCacheLimit) {
    // 书架重命名 / 重新导入后旧书名不会再被问到；整表清空最简单，也保证
    // 内存上限恒定（约 512 条，每条几十字节的派生字符串）。
    _spineTitleCache.clear();
  }
  _spineTitleCache[rawTitle] = parsed;
  return parsed;
}

/// 解析缓存：`parseSpineTitle` 是纯函数（只依赖入参书名），但内部有
/// 二十多个 RegExp 与多轮字符串重写。书架每次 build 都要为每本书求
/// `shelfSpineWidth` / `shelfBaseColor`，排序与开书场景也会反复解析同一个
/// 书名；缓存命中后这些都变成一次 Map 查找，结果完全等价。
///
/// 上限 512 条，超限整表清空（书库远小于此；旧书名也不会再被访问）。
final Map<String, SpineTitle> _spineTitleCache = <String, SpineTitle>{};
const int _spineTitleCacheLimit = 512;

// ───────────────────────── 自然排序 ─────────────────────────

bool _isDigit(int r) => r >= 0x30 && r <= 0x39;

bool _isCnNum(int r) => _cnNumChars.contains(String.fromCharCode(r));

int _compareDigitRuns(String a, String b) {
  final x = a.replaceFirst(RegExp(r'^0+'), '');
  final y = b.replaceFirst(RegExp(r'^0+'), '');
  if (x.length != y.length) return x.length.compareTo(y.length);
  return x.compareTo(y);
}

/// 自然比较：数字（阿拉伯 / 全角 / 中文数字「一二三」与「壹贰叁」）按数值比，
/// 其余按字符比；大小写不敏感，符号已在外层清洗。
int compareNatural(String a, String b) {
  final x = foldWidth(a).toLowerCase();
  final y = foldWidth(b).toLowerCase();
  var i = 0, j = 0;
  while (i < x.length && j < y.length) {
    final cx = x.codeUnitAt(i), cy = y.codeUnitAt(j);
    final nx = _isDigit(cx), ny = _isDigit(cy);
    if (nx && ny) {
      var ie = i;
      while (ie < x.length && _isDigit(x.codeUnitAt(ie))) {
        ie++;
      }
      var je = j;
      while (je < y.length && _isDigit(y.codeUnitAt(je))) {
        je++;
      }
      final c = _compareDigitRuns(x.substring(i, ie), y.substring(j, je));
      if (c != 0) return c;
      i = ie;
      j = je;
      continue;
    }
    final cnx = _isCnNum(cx), cny = _isCnNum(cy);
    if (cnx && cny) {
      var ie = i;
      while (ie < x.length && _isCnNum(x.codeUnitAt(ie))) {
        ie++;
      }
      var je = j;
      while (je < y.length && _isCnNum(y.codeUnitAt(je))) {
        je++;
      }
      final sx = x.substring(i, ie), sy = y.substring(j, je);
      final va = parseChineseNumber(sx), vb = parseChineseNumber(sy);
      if (va != null && vb != null) {
        if (va != vb) return va.compareTo(vb);
      } else {
        final c = sx.compareTo(sy);
        if (c != 0) return c;
      }
      i = ie;
      j = je;
      continue;
    }
    if (nx != ny) return nx ? -1 : 1;
    if (cnx != cny) return cnx ? -1 : 1;
    if (cx != cy) return cx < cy ? -1 : 1;
    i++;
    j++;
  }
  return (x.length - i).compareTo(y.length - j);
}

/// 书架「按书名排序」的比较器：
/// 先比纯名字（自然序），同名再比卷号（数字 / 罗马数字 / 中文数字统一成整数），
/// 最后按原始标题兜底保证稳定。
int compareShelfTitles(String a, String b) {
  final pa = parseSpineTitle(a), pb = parseSpineTitle(b);
  final c = compareNatural(pa.title, pb.title);
  if (c != 0) return c;
  // 同系列：显式「第X部」优先，再按卷 / 册。
  //
  // 裸数字写法（故事 2 / 故事 II / 故事（2） / 故事①）现在同时记 part 与
  // volume，但它们只是卷号的另一种写法：排序时留在卷号这一档（不因 part
  // 非空就整体排到所有「第X卷」之后），保持原来「故事 II 与 第2卷 同档」
  // 的排序结果。显式「第X部」会有 displayTitle，或部号与卷号不同。
  final partA = _explicitSortPart(pa), partB = _explicitSortPart(pb);
  if (partA != partB) return partA.compareTo(partB);
  final va = pa.volume ?? 0, vb = pb.volume ?? 0;
  if (va != vb) return va.compareTo(vb);
  return compareNatural(foldWidth(a), foldWidth(b));
}

int _explicitSortPart(SpineTitle t) {
  final part = t.part;
  if (part == null) return 0;
  final explicit = t.displayTitle != null || part != t.volume;
  return explicit ? part : 0;
}

// ───────────────────────── 配色与尺寸 ─────────────────────────

int _fnv1a(String s) {
  var h = 0x811C9DC5;
  for (final r in s.runes) {
    h ^= r & 0xFF;
    h = (h * 0x01000193) & 0xFFFFFFFF;
  }
  return h;
}

/// 同一部书（同系列名）在书架上统一装帧：底色只由系列名决定。
int shelfPaletteIndex(ShelfTheme shelf, BookData book) {
  final t = parseSpineTitle(book.title);
  return _fnv1a(t.title) % shelf.palette.length;
}

/// 书脊底色：同系列（同纯名字）严格同色，不做深浅错落。
///
/// 一套多卷书在书架上应当像「同批装帧」那样一致；卷次差异由下脊的
/// 卷号金线标识，不需要再用底色深浅去暗示，否则一排同系列书颜色
/// 忽深忽浅、显得不统一。
Color shelfBaseColor(ShelfTheme shelf, BookData book) {
  final t = parseSpineTitle(book.title);
  return shelf.palette[_fnv1a(t.title) % shelf.palette.length];
}

/// 书脊厚度：按字数分档后再按书籍 id 做 ±10% 的稳定抖动，让一整套书不齐整得像栅栏。
double shelfSpineWidth(ShelfTheme shelf, BookData book) {
  final t = parseSpineTitle(book.title);
  final base = shelf.spineWidth(book.totalChars);
  // 书脊标签已限制在约 10 字（不再显示完整长名）：只在 9–10 字时给一点
  // 余量（最多 +1.4dp），不按完整书名无限加宽。
  final labelChars = t.spineLabel().replaceAll(' ', '').characters.length;
  final extra = ((labelChars - 8).clamp(0, 3) * 0.7).toDouble();
  final rng = SeededRng(staticSeed(book.id, 11));
  return (base + extra) * (0.90 + rng.unit(5) * 0.20);
}
