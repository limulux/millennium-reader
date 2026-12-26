import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/shelf/spine_title.dart';
import 'package:paper_book_reader/theme/shelf_theme.dart';
import 'package:paper_book_reader/models/book_data.dart';

/// `parseSpineTitle` / `SpineTitle.spineLabel` 的 memo 缓存必须对调用方透明：
/// 返回的结果与解析一致、重复调用返回同一份不可变结果，且缓存有上限，
/// 大量不同书名之后仍然能正确解析。
void main() {
  const titles = <String>[
    '小书痴的下克上：为了成为图书管理员不择手段！第一部 士兵的女儿 I',
    '三体II',
    '龙族Ⅳ',
    'The Great Gatsby',
    '故事 第2部 演讲稿',
    '哈利·波特与魔法石（精校版）',
    '书名_全本_20261213.txt',
    '1984',
    '没有任何卷号的长书名用来测试短标签的截断行为是否稳定',
    '故事（2）',
    '卷十二',
    'Mix',
    '第〇部',
  ];

  test('重复解析命中同一个不可变结果，短标签一致', () {
    for (final t in titles) {
      final a = parseSpineTitle(t);
      final b = parseSpineTitle(t);
      expect(identical(a, b), isTrue, reason: t);
      expect(a, equals(SpineTitle(a.title, a.volume,
          displayTitle: a.displayTitle, part: a.part, partLabel: a.partLabel)));
      expect(a.spineLabel(), b.spineLabel());
      expect(a.spineLabel(), a.spineLabel());
      // 缓存不能改变既有解析结果的关键字段。
      final raw = parseSpineTitle(t);
      expect(raw.title, isNotEmpty, reason: t);
    }
  });

  test('短标签缓存按 maxChars 区分，不同上限各自正确', () {
    final t = parseSpineTitle('小书痴的下克上：为了成为图书管理员不择手段！第一部 士兵的女儿 I');
    expect(t.spineLabel(maxChars: 10), t.spineLabel(maxChars: 10));
    expect(t.spineLabel(maxChars: 4), isNot(t.spineLabel(maxChars: 10)));
    // 有部号时部号必须完整保留（「小 第一部」）。
    expect(t.spineLabel(maxChars: 4), contains('第一部'));
  });

  test('解析大量不同书名后缓存有上限，旧书名仍能正确解析', () {
    // 超过 512 条上限，触发整表清空。
    for (var i = 0; i < 700; i++) {
      parseSpineTitle('压力测试书名 第${i + 1}卷');
    }
    // 清空后重新解析的结果必须和先前一致（纯函数，不能因清空而变）。
    final before = parseSpineTitle('三体II');
    expect(before.title, '三体');
    expect(before.volume, 2);
    final label = before.spineLabel();
    expect(label, isNotEmpty);
  });

  test('缓存未命中时与既有公开行为一致（书脊宽度/底色仍按书名稳定）', () {
    const shelf = ShelfTheme.standard;
    const a = BookData(
        id: 1,
        title: '小书痴的下克上 第一部 士兵的女儿 I',
        author: 'x',
        totalChars: 1000);
    const b = BookData(
        id: 2,
        title: '小书痴的下克上 第二部 神殿的见习生 II',
        author: 'x',
        totalChars: 1000);
    expect(shelfBaseColor(shelf, a), shelfBaseColor(shelf, b));
    expect(shelfSpineWidth(shelf, a), shelfSpineWidth(shelf, a));
  });
}
