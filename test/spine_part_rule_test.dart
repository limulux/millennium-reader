import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/shelf/spine_title.dart';

/// 「第几部」统一数字规则的表驱动测试：
/// 阿拉伯（半角/全角）、中文小写/大写、罗马（ASCII/Unicode）、圈号、括号数字
/// 都要识别成 part 整数，并把 partLabel 规范化成中文「第N部」；
/// 同时验证卷号写法与易误判书名不会被强行当成“部”。
void main() {
  group('chinesePartLabel：中文小写数字规范化', () {
    const cases = <int, String>{
      1: '第一部',
      2: '第二部',
      3: '第三部',
      9: '第九部',
      10: '第十部',
      11: '第十一部',
      12: '第十二部',
      19: '第十九部',
      20: '第二十部',
      21: '第二十一部',
      99: '第九十九部',
      100: '第一百部',
      101: '第一百零一部',
      105: '第一百零五部',
      110: '第一百一十部',
      111: '第一百一十一部',
      120: '第一百二十部',
      200: '第二百部',
      202: '第二百零二部',
      999: '第九百九十九部',
      1000: '第一千部',
      1005: '第一千零五部',
      1010: '第一千零一十部',
      2024: '第二千零二十四部',
    };
    cases.forEach((n, label) {
      test('$n → $label', () => expect(chinesePartLabel(n), label));
    });
  });

  group('罗马数字解析：ASCII 与 Unicode 罗马数字', () {
    test('Ⅰ Ⅱ Ⅲ Ⅳ Ⅴ Ⅸ Ⅻ 等与 ASCII 写法等价', () {
      expect(parseRomanNumeral('Ⅰ'), 1);
      expect(parseRomanNumeral('Ⅱ'), 2);
      expect(parseRomanNumeral('Ⅲ'), 3);
      expect(parseRomanNumeral('Ⅳ'), 4);
      expect(parseRomanNumeral('Ⅴ'), 5);
      expect(parseRomanNumeral('Ⅸ'), 9);
      expect(parseRomanNumeral('Ⅻ'), 12);
      expect(parseRomanNumeral('ⅰ'), 1);
      expect(parseRomanNumeral('ⅳ'), 4);
      // 仍是严格写法：非罗马字母 / 乱序不认。
      expect(parseRomanNumeral('ABC'), isNull);
      expect(parseRomanNumeral('IIII'), isNull);
    });
  });

  group('显式「第X部」：各种数字写法统一成中文「第N部」', () {
    const cases = <(String, int, String)>[
      ('故事 第2部', 2, '第二部'), // 半角阿拉伯
      ('故事 第２部', 2, '第二部'), // 全角阿拉伯
      ('故事 第贰部', 2, '第二部'), // 中文大写
      ('故事 第貳部', 2, '第二部'), // 繁体大写（也归一到中文小写）
      ('故事 第II部', 2, '第二部'), // ASCII 罗马
      ('故事 第Ⅱ部', 2, '第二部'), // Unicode 罗马
      ('故事 第②部', 2, '第二部'), // 圈号
      ('故事 第十二部', 12, '第十二部'), // 中文小写
      ('故事 第壹拾贰部', 12, '第十二部'), // 大写混合
      ('故事 第拾贰部', 12, '第十二部'), // 大写「拾」
      ('故事 第21部', 21, '第二十一部'),
      ('故事 第105部', 105, '第一百零五部'),
      ('故事 第一百零五部', 105, '第一百零五部'),
      ('故事 第100部', 100, '第一百部'),
      ('故事 第11部', 11, '第十一部'),
      ('故事 第20部', 20, '第二十部'),
      ('故事 第XIV部', 14, '第十四部'),
      ('故事 第Ⅴ部', 5, '第五部'),
    ];
    for (final (input, n, label) in cases) {
      test(input, () {
        final t = parseSpineTitle(input);
        expect(t.title, '故事', reason: input);
        expect(t.part, n, reason: input);
        expect(t.partLabel, label, reason: input);
        expect(t.volume, n, reason: input);
        expect(t.displayTitle, '故事 $label', reason: input);
        expect(t.spineLabel(), '故事 $label', reason: input);
      });
    }
  });

  group('显式「第X部 + 部名」：displayTitle 保留完整名，spineLabel 只留主名+第N部', () {
    test('阿拉伯/大写/罗马/圈号都保留部名并规范化部号', () {
      for (final (input, label) in <(String, String)>[
        ('故事 第2部 演讲稿', '第二部'),
        ('故事 第贰部 演讲稿', '第二部'),
        ('故事 第II部 演讲稿', '第二部'),
        ('故事 第②部 演讲稿', '第二部'),
      ]) {
        final t = parseSpineTitle(input);
        expect(t.title, '故事', reason: input);
        expect(t.part, 2, reason: input);
        expect(t.partLabel, label, reason: input);
        expect(t.displayTitle, '故事 $label 演讲稿', reason: input);
        expect(t.spineName, '故事 $label 演讲稿', reason: input);
        expect(t.spineLabel(), '故事 $label', reason: input);
      }
    });

    test('原有样例保持不变', () {
      final t = parseSpineTitle('斗破苍穹 第二部 演讲稿');
      expect(t, const SpineTitle('斗破苍穹', 2,
          displayTitle: '斗破苍穹 第二部 演讲稿',
          part: 2,
          partLabel: '第二部'));
      expect(t.spineLabel(), '斗破苍穹 第二部');
    });

    test('第X部与卷号并存：卷号优先，部号仍保留并规范化', () {
      final t = parseSpineTitle('故事 第2部 第3卷');
      expect(t.title, '故事');
      expect(t.volume, 3);
      expect(t.part, 2);
      expect(t.partLabel, '第二部');
      expect(t.displayTitle, '故事 第二部');
      expect(t.spineLabel(), '故事 第二部');
    });

    test('括号里的第X部也不丢', () {
      final t = parseSpineTitle('故事（第2部 演讲稿）');
      expect(t.title, '故事');
      expect(t.part, 2);
      expect(t.partLabel, '第二部');
      expect(t.volume, 2);
      expect(t.spineLabel(), '故事 第二部');
      expect(t.spineName, '故事 第二部');
    });
  });

  group('末尾裸数字 / 裸罗马 / 裸中文大写 / 括号数字 / 圈号：也算第几部', () {
    const cases = <(String, int, String)>[
      // 末尾裸阿拉伯数字（紧贴 / 空格 / 全角）
      ('故事 2', 2, '第二部'),
      ('故事2', 2, '第二部'),
      ('故事 ２', 2, '第二部'),
      ('故事２', 2, '第二部'),
      ('故事 8', 8, '第八部'),
      ('故事 10', 10, '第十部'),
      ('故事 12', 12, '第十二部'),
      ('故事 99', 99, '第九十九部'),
      // 末尾裸罗马数字（ASCII / Unicode，空格或紧贴汉字）
      ('故事 II', 2, '第二部'),
      ('故事 Ⅳ', 4, '第四部'),
      ('故事 Ⅻ', 12, '第十二部'),
      // 末尾裸中文大写
      ('故事 贰', 2, '第二部'),
      ('故事贰', 2, '第二部'),
      ('故事 壹拾贰', 12, '第十二部'),
      ('故事 贰拾壹', 21, '第二十一部'),
      // 末尾裸中文小写：空格分隔（或紧贴的多字）
      ('故事 二', 2, '第二部'),
      ('故事 十二', 12, '第十二部'),
      ('故事十二', 12, '第十二部'),
      ('故事 一百零五', 105, '第一百零五部'),
      // 括号数字（全角 / 半角）
      ('故事（2）', 2, '第二部'),
      ('故事 (2)', 2, '第二部'),
      ('故事（二）', 2, '第二部'),
      ('故事（贰）', 2, '第二部'),
      ('故事（II）', 2, '第二部'),
      ('故事（Ⅱ）', 2, '第二部'),
      // 圈号 ①-⑳（及 ⑴-⒛ 等圈号变体）
      ('故事①', 1, '第一部'),
      ('故事 ③', 3, '第三部'),
      ('故事⑳', 20, '第二十部'),
      ('故事 \u2474', 1, '第一部'), // ⑴
      ('故事 \u2475', 2, '第二部'), // ⑵
    ];
    for (final (input, n, label) in cases) {
      test(input, () {
        final t = parseSpineTitle(input);
        expect(t.title, '故事', reason: input);
        expect(t.part, n, reason: input);
        expect(t.partLabel, label, reason: input);
        expect(t.volume, n, reason: input);
        // 裸数字写法没有显式「第X部 + 部名」，displayTitle 保持 null（spineName=纯名）。
        expect(t.displayTitle, isNull, reason: input);
        expect(t.spineLabel(), '故事 $label', reason: input);
      });
    }

    test('紧贴汉字的罗马数字：三体II / 龙族IV / 龙族Ⅳ', () {
      for (final (input, title, n, label) in <(String, String, int, String)>[
        ('三体II', '三体', 2, '第二部'),
        ('龙族IV', '龙族', 4, '第四部'),
        ('龙族Ⅳ', '龙族', 4, '第四部'),
      ]) {
        final t = parseSpineTitle(input);
        expect(t.title, title, reason: input);
        expect(t.part, n, reason: input);
        expect(t.partLabel, label, reason: input);
        expect(t.volume, n, reason: input);
        expect(t.spineLabel(), '$title $label', reason: input);
      }
    });

    test('英文书名尾裸数字同样按部号处理（Dune 2）', () {
      final t = parseSpineTitle('Dune 2');
      expect(t.title, 'Dune');
      expect(t.part, 2);
      expect(t.partLabel, '第二部');
      expect(t.volume, 2);
    });

    test('显式第X部优先于尾裸数字/罗马：卷号仍归 volume', () {
      final t = parseSpineTitle('小书痴的下克上 第一部 士兵的女儿 II');
      expect(t.title, '小书痴的下克上');
      expect(t.part, 1);
      expect(t.partLabel, '第一部');
      expect(t.volume, 2); // 尾部 II 是部内卷号，不覆盖显式第一部
      expect(t.displayTitle, '小书痴的下克上 第一部 士兵的女儿');
      expect(t.spineLabel(), '小书痴的下克上 第一部');
    });

    test('同一部书的各种数字写法归到同一系列纯名（同系列同色）', () {
      const inputs = <String>[
        '故事 2',
        '故事 II',
        '故事 贰',
        '故事（2）',
        '故事②',
        '故事 第二部',
        '故事 第2部',
      ];
      for (final input in inputs) {
        final t = parseSpineTitle(input);
        expect(t.title, '故事', reason: input);
        expect(t.part, 2, reason: input);
        expect(t.partLabel, '第二部', reason: input);
      }
    });
  });

  group('误判防护：不是部号的书名 / 卷号写法保持原行为', () {
    test('经典易误判书名不产生 part / partLabel', () {
      const inputs = <String>[
        '1984',
        '一九八四',
        '三体',
        '唯一',
        '独一无二',
        '说一不二',
        '百年孤独',
        '龙族',
        '龙族（无数字）',
        'The Mix', // 小写英文词，不是罗马数字
        '故事 1984', // 四位数不是部号
        '故事 2024',
      ];
      for (final input in inputs) {
        final t = parseSpineTitle(input);
        expect(t.part, isNull, reason: input);
        expect(t.partLabel, isNull, reason: input);
        expect(t.spineLabel(), isNot(contains('部')), reason: input);
      }
      // 纯数字 / 无数字书名原样保留。
      expect(parseSpineTitle('1984'), const SpineTitle('1984', null));
      expect(parseSpineTitle('一九八四'), const SpineTitle('一九八四', null));
      expect(parseSpineTitle('三体'), const SpineTitle('三体', null));
      expect(parseSpineTitle('唯一'), const SpineTitle('唯一', null));
      expect(parseSpineTitle('百年孤独'), const SpineTitle('百年孤独', null));
      expect(parseSpineTitle('龙族'), const SpineTitle('龙族', null));
      // 四位数不认成部号（「故事 1984」的 1984 仍按原有的年份尾巴规则处理，
      // 这里只断言 part / partLabel；「故事 2345」则原样保留在书名里）。
      expect(parseSpineTitle('故事 1984').part, isNull);
      expect(parseSpineTitle('故事 2024').part, isNull);
      expect(parseSpineTitle('故事 2345'), const SpineTitle('故事 2345', null));
    });

    test('罗马字母拼成的英文词（MIX / DIM）不当部号', () {
      // 仍按原有“尾罗马=卷号”的行为处理 volume，但绝不能输出“第N部”。
      expect(parseSpineTitle('故事 MIX').part, isNull);
      expect(parseSpineTitle('故事 MIX').partLabel, isNull);
      expect(parseSpineTitle('故事 DIM').part, isNull);
      expect(parseSpineTitle('故事 DIM').partLabel, isNull);
    });

    test('卷 / 册 / 篇 / 集 / 上中下 / Vol 仍只做卷号，不强改成部', () {
      const cases = <(String, int)>[
        ('故事 第12卷', 12),
        ('故事 第3册', 3),
        ('故事 第1篇', 1),
        ('故事 第4集', 4),
        ('故事 第壹卷', 1),
        ('故事 第十一卷', 11),
        ('故事 卷十二', 12),
        ('故事 卷12', 12),
        ('故事 上册', 1),
        ('故事 中册', 2),
        ('故事 下册', 3),
        ('故事 Vol.4', 4),
        ('故事 Volume 3', 3),
        ('故事（第3卷）', 3),
        ('故事（中）', 2),
        ('The Great Gatsby Vol.2', 2),
      ];
      for (final (input, volume) in cases) {
        final t = parseSpineTitle(input);
        expect(t.part, isNull, reason: input);
        expect(t.partLabel, isNull, reason: input);
        expect(t.volume, volume, reason: input);
        expect(t.spineLabel(), isNot(contains('部')), reason: input);
      }
    });

    test('「第0部」/ 裸 0 不算部号', () {
      expect(parseSpineTitle('故事 0').part, isNull);
      expect(parseSpineTitle('故事 第0部').part, isNull);
      expect(parseSpineTitle('故事 第0部').partLabel, isNull);
    });
  });

  group('spineLabel：约 10 字、部号优先、主名过长截主名', () {
    test('裸数字写法与显式写法一样，部号始终可见', () {
      expect(parseSpineTitle('故事 2').spineLabel(), '故事 第二部');
      expect(parseSpineTitle('故事2').spineLabel(), '故事 第二部');
      expect(parseSpineTitle('故事 II').spineLabel(), '故事 第二部');
      expect(parseSpineTitle('故事 Ⅳ').spineLabel(), '故事 第四部');
      expect(parseSpineTitle('故事 贰').spineLabel(), '故事 第二部');
      expect(parseSpineTitle('故事（2）').spineLabel(), '故事 第二部');
      expect(parseSpineTitle('故事 第贰部').spineLabel(), '故事 第二部');
      expect(parseSpineTitle('斗破苍穹 第2部 演讲稿').spineLabel(), '斗破苍穹 第二部');
      expect(parseSpineTitle('斗破苍穹 第2部 演讲稿').spineName, '斗破苍穹 第二部 演讲稿');
    });

    test('主名过长：截主名给部号让位，非空格字符约 10 个', () {
      final long = parseSpineTitle('在异世界获得超强能力的我在现实世界照样无敌 2');
      expect(long.title, '在异世界获得超强能力的我在现实世界照样无敌');
      expect(long.part, 2);
      expect(long.partLabel, '第二部');
      expect(long.spineLabel(), '在异世界获得超 第二部');
      expect(long.spineLabel().replaceAll(' ', '').length, 10);
      // 超过 99 的部号（三字以上）同样优先保留。
      final big = parseSpineTitle('在异世界获得超强能力的我在现实世界照样无敌 第105部');
      expect(big.spineLabel(), '在异世界 第一百零五部');
    });

    test('没有部号时保持原截断规则（末尾留白，不画省略号）', () {
      expect(parseSpineTitle('故事 第12卷').spineLabel(), '故事');
      expect(parseSpineTitle('故事 上册').spineLabel(), '故事');
      expect(parseSpineTitle('故事 Vol.4').spineLabel(), '故事');
      expect(
          parseSpineTitle('一个很长很长的中文书名用来测试多列竖排显示效果到底如何')
              .spineLabel(),
          '一个很长很长的中文书 ');
      expect(parseSpineTitle('The Lord of the Rings Vol.2').spineLabel(), 'The Lord ');
      expect(parseSpineTitle('三体').spineLabel(), '三体');
      expect(parseSpineTitle('1984').spineLabel(), '1984');
    });
  });

  group('排序：显式第X部优先于卷号；裸数字仍留在卷号档（保持原顺序）', () {
    test('故事 II 仍与第2卷同档，不会被 part 推到最后', () {
      final list = ['故事 II', '故事 第2卷', '故事 第一卷', '故事 第10卷'];
      list.sort(compareShelfTitles);
      expect(list, ['故事 第一卷', '故事 II', '故事 第2卷', '故事 第10卷']);
    });

    test('裸数字/裸罗马/括号数字同值排序稳定', () {
      final list = ['故事 第2卷', '故事（2）', '故事 2', '故事 II', '故事 第一卷'];
      list.sort(compareShelfTitles);
      expect(list, ['故事 第一卷', '故事 2', '故事 II', '故事 第2卷', '故事（2）']);
    });

    test('显式第X部优先：第二部第1卷 排在 第一部第2卷 之后仍按部号', () {
      final list = [
        '故事 第二部 第1卷',
        '故事 第一部 第2卷',
        '故事 第一部 第1卷',
        '故事 第二部 第2卷',
      ];
      list.sort(compareShelfTitles);
      expect(list, [
        '故事 第一部 第1卷',
        '故事 第一部 第2卷',
        '故事 第二部 第1卷',
        '故事 第二部 第2卷',
      ]);
    });
  });
}
