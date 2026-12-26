import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/shelf/spine_title.dart';

/// 用户：「把导入文件书脊的符号忽略掉只导入字」+「书脊上没标第几部」。
/// 这些用例锁住：尾挂标签/符号不再挡住数字；数字夹在书名和副题中间也算第几部。
void main() {
  group('导入文件名：符号先剥掉，只按字排', () {
    test('尾部【完结】/（精校版）/！不再挡住裸数字与罗马部号', () {
      for (final raw in [
        '小书痴的下克上 1（精校版）',
        '小书痴的下克上 1（精校版） ',
        '小书痴的下克上 IV（完结）',
        '小书痴的下克上 第1部 士兵的女儿【完结】',
        '小书痴的下克上 第一部！',
      ]) {
        final t = parseSpineTitle(raw);
        expect(t.part, isNotNull, reason: raw);
        expect(t.spineLabel(), contains('第'), reason: raw);
        expect(t.title, '小书痴的下克上', reason: raw);
      }
      expect(parseSpineTitle('小书痴的下克上 IV（完结）').partLabel, '第四部');
      expect(parseSpineTitle('小书痴的下克上 1（精校版）').partLabel, '第一部');
    });

    test('符号不进入书脊字（already sanitized）：·：！？【】（）一律剥掉', () {
      final t = parseSpineTitle('小书痴的下克上：为了成为图书管理员不择手段！ 1、士兵的女儿（精校版）');
      expect(t.title, '小书痴的下克上');
      expect(t.part, 1);
      expect(t.spineLabel(), '小书痴的下克上 第一部');
      expect(t.displayTitle, '小书痴的下克上 第一部 士兵的女儿');
      expect(t.spineLabel(), isNot(contains('：')));
      expect(t.spineLabel(), isNot(contains('！')));
    });
  });

  group('数字夹在主书名与副题中间 → 第几部', () {
    test('阿拉伯 / 全角 / 罗马 / Unicode 罗马 / 中文小写大写 / 圈号括号', () {
      const cases = <String, int>{
        '小书痴的下克上 1 士兵的女儿': 1,
        '小书痴的下克上 1、士兵的女儿': 1,
        '小书痴的下克上 １ 士兵的女儿': 1,
        '小书痴的下克上 Ⅰ 士兵的女儿': 1,
        '小书痴的下克上 Ⅱ 士兵的女儿': 2,
        '小书痴的下克上 十二 士兵的女儿': 12,
        '小书痴的下克上 贰 士兵的女儿': 2,
        '小书痴的下克上 第2 士兵的女儿': 2,
      };
      for (final e in cases.entries) {
        final t = parseSpineTitle(e.key);
        expect(t.part, e.value, reason: e.key);
        expect(t.partLabel, chinesePartLabel(e.value), reason: e.key);
        expect(t.title, '小书痴的下克上', reason: e.key);
        expect(t.spineLabel(), contains(t.partLabel!), reason: e.key);
        expect(t.displayTitle, '小书痴的下克上 ${t.partLabel} 士兵的女儿',
            reason: e.key);
        expect(t.volume, e.value, reason: e.key);
      }
    });

    test('副题会进 displayTitle，但书脊只排主名 + 第N部（约 10 字）', () {
      final t = parseSpineTitle('小书痴的下克上 1 士兵的女儿');
      expect(t.spineLabel(), '小书痴的下克上 第一部');
      expect(t.displayTitle, '小书痴的下克上 第一部 士兵的女儿');
    });

    test('误判防护：词内数字 / 周年 / 年份 / 结尾数字不抢部号', () {
      for (final raw in [
        '天龙八部',
        '百年孤独 50周年纪念版',
        '万历十五年',
        '1Q84',
        '1984',
        '三体',
        '孤独的美食家',
        '一百年以后',
      ]) {
        final t = parseSpineTitle(raw);
        expect(t.part, isNull, reason: raw);
      }
    });
  });
}
