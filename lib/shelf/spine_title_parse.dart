part of 'spine_title.dart';

SpineTitle _parseSpineTitle(String rawTitle) {
  var t = foldWidth(rawTitle.trim());
  // 扩展名
  t = t
      .replaceAll(
          RegExp(r'\.(txt|epub|mobi|azw3|azw|pdf|docx?)$', caseSensitive: false),
          '')
      .trim();
  // 书名号只是包裹符号
  t = t.replaceAll(RegExp(r'[《》]'), ' ');
  // 解析前把不参与排版的符号 / 标签剥掉（只留字与数字）：尾巴挂【完结】、
  // （精校版）、！等不再挡住数字规则；这也是书脊“只导入字”的排版原则。
  t = stripSpineDecorations(t);
  // 作者尾巴：作者：xxx / 作者 xxx / by xxx
  final author = RegExp(r'作者\s*[：:]?|\bby\s+', caseSensitive: false).firstMatch(t);
  if (author != null && author.start > 0) {
    t = t.substring(0, author.start).trim();
  }

  // 没有「卷 / 册 / 篇 / 集」等单位、只靠数字写法认出来的部号候选：
  // 故事 2 / 故事 II / 故事 贰 / 故事（2） / 故事① …
  // 显式「第X部」优先级最高；卷 / 册 / 篇 / 集 / 上中下 / Vol.x 从不设置它。
  int? barePart;
  final explicitInRaw = _explicitPart.firstMatch(t);

  int? volume;
  String? head;

  void take(RegExpMatch? m, {bool truncate = true}) {
    if (m == null || volume != null) return;
    final v = _readVolumeToken(m.group(1) ?? '');
    if (v == null) return;
    volume = v;
    if (truncate) head = t.substring(0, m.start).trim();
  }

  // 0) 末尾裸数字：书名2 / …第一部 士兵的女儿 2（优先于「第X部」，
  //    因为「第一部」常常是部名而不是卷次）。排除 1984 这种整名是数字、
  //    「卷12」这种已被卷字标明的写法。尾裸数字同时也是部号候选
  //    （故事 2 → 第二部），但与显式「第X部」并存时以显式部号为准。
  if (volume == null) {
    final tail = RegExp(r'([0-9]+)\s*$').firstMatch(t);
    if (tail != null) {
      final digits = tail.group(1)!;
      final before = t.substring(0, tail.start).trimRight();
      // 「故事 第二部 3」：部号后的裸数字是这一部的卷号，不因前面是「部」
      // 就被当成已被占用的单位拒收。
      final afterPart = _partUnitTail.hasMatch(before);
      // 「1Q84」「F91」这类字母型号的尾数字不是卷号。
      final gluedToLetter = tail.start > 0 &&
          _isAsciiAlnum(t.codeUnitAt(tail.start - 1));
      if (digits.length <= 2 &&
          !gluedToLetter &&
          before.isNotEmpty &&
          (afterPart || !_endsWithVolumeUnit(before)) &&
          sanitizeSpineName(before).isNotEmpty) {
        final v = int.tryParse(digits);
        if (v != null && v > 0) {
          volume = v;
          head = before;
          // 跟在部号后的尾数字是卷号，不是部号候选。
          if (!afterPart) barePart = v;
        }
      }
    }
  }
  // 1) 明确写着「卷 / 册 / 集 / 篇」的：最可信，优先于「第X部」
  take(_volDiStrong.firstMatch(t));
  // 2) （第X卷）/（X）/（上）/（第X部）
  if (volume == null) {
    final m = _volBracket.firstMatch(t);
    if (m != null) {
      final token = m.group(1)!;
      final unit = m.group(2);
      final v = _readVolumeToken(token);
      if (v != null) {
        volume = v;
        head = (t.substring(0, m.start) + t.substring(m.end)).trim();
        final numeral = _readNumeralToken(token);
        if (numeral != null) {
          if (unit == '部') {
            // 「（第X部）」「（X部）」明确是部号。
            barePart = numeral;
          } else if (unit == null && numeral <= 999) {
            // 裸括号数字（2）/(二)/(II)/(①)：是部号写法之一。
            barePart = numeral;
          }
        }
      }
    }
  }
  // 3) 卷十二 / 卷之三
  if (volume == null) take(_volJuan.firstMatch(t));
  // 4) Vol.2 / Volume 3
  if (volume == null) take(_volArabic.firstMatch(t));
  // 5) 上册 / 中卷 / 下部
  if (volume == null) take(_volSide.firstMatch(t));
  // 6) ①②③：圈号本身没有别的含义，直接当部号。
  //    「第②部」里的圈号属于显式部号，这里先跳过，交给后面的 part 规则。
  if (volume == null && explicitInRaw == null) {
    final m = RegExp('[$_circledRanges]').firstMatch(t);
    if (m != null) {
      final v = _circledNumber(m.group(0)!.runes.first);
      if (v != null) {
        volume = v;
        head = (t.substring(0, m.start) + t.substring(m.end)).trim();
        barePart = v;
      }
    }
  }
  // 7) 末尾罗马数字：书名 III / 三体II / 龙族Ⅳ
  if (volume == null) {
    final m = _volTailRoman.firstMatch(t);
    if (m != null) {
      final v = parseRomanNumeral(m.group(2)!);
      if (v != null) {
        // 紧贴汉字的罗马数字要把汉字留回书名（三体II → 三体 + 第二部）；
        // 前面是空格 / 括号等分隔符时，分隔符归尾部、不算书名。
        final cut = m.start + (m.group(1) == null ? 0 : 1);
        final before = t.substring(0, cut).trimRight();
        volume = v;
        head = before;
        // 只收 1..99：防 MIX（1009）/ DIM（499）这类由罗马字母拼成的
        // 英文词被当成“第1009部”；带卷 / 册 / 第 等单位的也不算部号。
        if (v <= 99 &&
            before.isNotEmpty &&
            !_endsWithVolumeUnit(before) &&
            sanitizeSpineName(before).isNotEmpty) {
          barePart = v;
        }
      }
    }
  }
  // 8) 末尾括号数字：书名（2）
  if (volume == null) {
    final m = _volTailParen.firstMatch(t);
    if (m != null) {
      final v = int.tryParse(m.group(1)!);
      if (v != null && v > 0) {
        volume = v;
        head = t.substring(0, m.start).trim();
        barePart = v;
      }
    }
  }
  // 8.5) 末尾裸中文数字：大写（壹贰叁…拾佰仟）可紧贴，小写需要空格分隔；
  //      紧贴的单字小写不收，防「唯一」「独一无二」「说一不二」被误判。
  if (volume == null) {
    final m = RegExp('([$_cnNumChars]+)\\s*\$').firstMatch(t);
    if (m != null) {
      final token = m.group(1)!;
      final rawBefore = t.substring(0, m.start);
      final before = rawBefore.trimRight();
      final separated = rawBefore.isNotEmpty && RegExp(r'\s$').hasMatch(rawBefore);
      final upperOnly =
          token.runes.every((r) => _cnUpperChars.contains(String.fromCharCode(r)));
      final v = parseChineseNumber(token);
      final attachedOk = upperOnly || token.runes.length >= 2;
      if (v != null &&
          v >= 1 &&
          v <= 999 &&
          before.isNotEmpty &&
          !_endsWithVolumeUnit(before) &&
          sanitizeSpineName(before).isNotEmpty &&
          (separated || attachedOk)) {
        volume = v;
        head = before;
        barePart = v;
      }
    }
  }
  // 9) 最后才认「第X部」：没有更明确的卷次时也拿它当卷号兜底，
  //    但**不截断书名**——「第X部 + 部名」要留在书脊上（见下方 part 处理）。
  if (volume == null) take(_volDiWeak.firstMatch(t), truncate: false);

  var work = head ?? t;

  // 标签 / 状态括号：整段丢掉
  work = work
      .replaceAll(RegExp(r'[【\[［][^】\]］]*[】\]］]'), ' ')
      .replaceAll(RegExp(r'[（(][^）)]*[）)]'), ' ')
      .replaceAll(RegExp(r'[｛{][^｝}]*[｝}]'), ' ');

  // 文件名里的日期尾巴：书名_全本_20261213、书名-2026-12-13
  work = work
      .replaceAll(RegExp(r'[\s\-_]+(?:19|20)\d{6}\s*$'), '')
      .replaceAll(RegExp(r'[\s\-_]+(?:19|20)\d{2}[-_.]?\d{2}[-_.]?\d{2}\s*$'), '')
      .replaceAll(RegExp(r'[\s\-_]+(?:19|20)\d{2}\s*$'), '');

  // 「第X部 + 部名」是书名的一部分（如「第一部 士兵的女儿」），不能丢：
  // 先从整段里取出来，冒号后的副标题照旧不上书脊，最后再把部名接回显示名。
  // 取 part 的时机在切冒号之前，因为「小书痴的下克上：为了成为图书管理员
  // 不择手段！第一部 士兵的女儿」的部名正好在冒号之后。
  int? explicitPart;
  String? partRaw;
  /// 「第二部 3 演讲稿」：部号后紧跟的独立数字是卷号，剩下的才是部名/副题。
  String? partTailRest;
  int? partTailVolume;
  final partMatch = _explicitPart.firstMatch(work);
  if (partMatch != null) {
    partRaw = work.substring(partMatch.start).trim();
    work = work.substring(0, partMatch.start).trimRight();
    explicitPart = _readNumeralToken(partMatch.group(1)!);
    final afterPart = partRaw.substring(partMatch.group(0)!.length).trim();
    final num = RegExp(r'^([0-9]+|[$_romanUpperChars]{2,}|[$_cnNumChars]+)(?=\s)')
        .firstMatch(afterPart);
    if (num != null) {
      final token = num.group(1)!;
      final rest = afterPart.substring(num.end).trim();
      if (rest.isNotEmpty && !_nonVolumeSuffix.hasMatch(rest)) {
        int? v;
        if (RegExp(r'^[0-9]+$').hasMatch(token)) {
          v = int.tryParse(token);
        } else if (RegExp('^[$_romanUpperChars]+\$').hasMatch(token)) {
          v = parseRomanNumeral(token);
          if (v != null && v > 99) v = null;
        } else {
          v = parseChineseNumber(token);
        }
        if (v != null && v >= 1 && v <= 999) {
          partTailVolume = v;
          partTailRest = rest;
        }
      }
    }
  }

  // 冒号之后是副标题，不上书脊；常见状态词尾巴循环剥。
  String clean(String s) {
    final colon = s.indexOf(RegExp(r'[：:]'));
    if (colon > 0) s = s.substring(0, colon);
    const meta = <String>[
      '精校全本', '精校版', '精校', '校对版', '校对无错', '校对', '全本', '完结',
      '全集', '全文字', '无删减', '未删减', '无删节', '无错版', '修改版', '修订版',
      '网络版', '出版书', '出版版', '完整版', '加番外', '含番外', '番外', '连载中',
      '连载', 'txt下载', 'txt', '下载', '二校', '终校',
    ];
    var changed = true;
    while (changed) {
      changed = false;
      s = s.replaceAll(RegExp(r'[\s\-_—·+|/]+$'), '').trim();
      final lower = s.toLowerCase();
      for (final w in meta) {
        if (lower.endsWith(w) && s.length > w.length) {
          s = s.substring(0, s.length - w.length).trim();
          changed = true;
          break;
        }
      }
    }
    return s;
  }

  var baseName = sanitizeSpineName(clean(work));
  final partName = partRaw == null ? '' : sanitizeSpineName(clean(partRaw));

  // 兜底：有些标题把「第X部」放在括号里（会被上面的括号清理整段删掉），
  // 或它在卷号之后被 head 截掉。再从原始串里找一次，保证第几部不丢。
  if (explicitPart == null && explicitInRaw != null) {
    explicitPart = _readNumeralToken(explicitInRaw.group(1)!);
  }

  // 数字夹在书名和副题中间（「小书痴的下克上 1 士兵的女儿」「…Ⅰ 士兵的女儿」
  // 「…十二 士兵的女儿」）：也算部号。只在没有显式部号、也没有卷/册等单位
  // 写法时启用，不抢既有规则。
  int? middlePart;
  String middleRest = '';
  if (explicitPart == null && barePart == null && volume == null) {
    final mid = _findMiddlePart(work);
    if (mid != null) {
      middlePart = mid.part;
      middleRest = mid.tail;
      work = mid.head;
      baseName = sanitizeSpineName(clean(work));
    }
  }

  // 显式「第X部」优先；没有显式部号时，裸数字 / 罗马 / 圈号 / 括号数字
  // 等写法也算部号。partLabel 一律规范成中文「第N部」。
  final part = explicitPart ?? barePart ?? middlePart;
  final partLabel = part == null ? null : chinesePartLabel(part);
  // 部号后解析出的卷号（「第二部 3 演讲稿」）只覆盖兜底/同值的卷号；
  // 明确的第X卷 / 第X册已在前面占好位，不被动摇。
  if (partTailVolume != null && (volume == null || volume == explicitPart)) {
    volume = partTailVolume;
  }
  if (part != null) volume ??= part;

  var name = baseName;
  if (name.isEmpty) name = partLabel ?? partName;
  if (name.isEmpty) name = sanitizeSpineName(clean(t));
  if (name.isEmpty) name = sanitizeSpineName(t);
  if (name.isEmpty) name = '书';

  String? display;
  if (baseName.isNotEmpty && explicitPart != null) {
    // 显式「第X部 + 部名」：displayTitle 保留完整名，只把部号统一成中文。
    // 例：故事 第2部 演讲稿 → 故事 第二部 演讲稿。
    final rest = partTailRest != null
        ? sanitizeSpineName(clean(partTailRest))
        : partName.replaceFirst(RegExp('^第[^部]{0,8}部'), '').trim();
    final full = rest.isEmpty ? '$name $partLabel' : '$name $partLabel $rest';
    if (full != name) display = full;
  } else if (baseName.isNotEmpty && middlePart != null) {
    // 中间数字部号：部名/副题接回 displayTitle（书脊短标签仍只排主名+第N部）。
    final rest = sanitizeSpineName(clean(middleRest));
    final full = rest.isEmpty ? '$name $partLabel' : '$name $partLabel $rest';
    if (full != name) display = full;
  } else if (baseName.isNotEmpty && partName.isNotEmpty) {
    // 部号写法解析失败（如「第〇部」）：保留原写法，别把部名丢了。
    final joined = '$name $partName';
    if (joined != name) display = joined;
  }
  return SpineTitle(name, volume,
      displayTitle: display, part: part, partLabel: partLabel);
}
