import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/shelf/spine_painter.dart';
import 'package:paper_book_reader/shelf/spine_title.dart';
import 'package:paper_book_reader/theme/shelf_theme.dart';

void main() {
  test('任意常见书名长度都完整放下，不越出书脊可用区域', () {
    for (final n in [1, 2, 7, 12, 16, 27, 40, 60]) {
      for (final w in [20.0, 30.0, 46.0]) {
        for (final hasVolume in [false, true]) {
          final f = fitSpineTitle(
              charCount: n, width: w, height: 195, hasVolume: hasVolume);
          final reason = 'n=$n w=$w hasVolume=$hasVolume';
          expect(f.capacity, greaterThanOrEqualTo(n), reason: reason);
          expect(f.fontSize, greaterThan(0), reason: reason);
          expect(f.blockHeight, lessThanOrEqualTo(f.usableHeight + 1e-6),
              reason: reason);
          expect(f.blockWidth, lessThanOrEqualTo(f.usableWidth + 1e-6),
              reason: reason);
        }
      }
    }
  });

  test('短名字号更大；长名用多列而不是裁字', () {
    final short =
        fitSpineTitle(charCount: 3, width: 35, height: 195, hasVolume: false);
    final long =
        fitSpineTitle(charCount: 27, width: 35, height: 195, hasVolume: false);
    expect(short.fontSize, greaterThan(long.fontSize));
    expect(long.capacity, greaterThanOrEqualTo(27));
    expect(long.columns, greaterThan(1));
    // 30px 宽的脊，27 字书名仍保持可读字号。
    expect(
        fitSpineTitle(charCount: 27, width: 30, height: 195, hasVolume: false)
            .fontSize,
        greaterThanOrEqualTo(8));
  });

  test('书脊只按约 10 字的短标签微调宽度，不再按完整长名无限加宽', () {
    const shelf = ShelfTheme.standard;
    const a = BookData(id: 1, title: '故事', author: 'x', totalChars: 1000);
    const b = BookData(
        id: 1,
        title: '一个很长很长的中文书名用来测试多列竖排显示效果到底如何',
        author: 'x',
        totalChars: 1000);
    // 10 字标签只多给约 1.4dp 的余量（不会再 +10dp 把书架撑宽）。
    expect(shelfSpineWidth(shelf, b), greaterThan(shelfSpineWidth(shelf, a)));
    expect(shelfSpineWidth(shelf, b),
        lessThan(shelfSpineWidth(shelf, a) + 3));
  });

  test('同系列各部的底色一致（第X部不参与配色哈希）', () {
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
  });
}
