import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/layout/book_spread.dart';
import 'package:paper_book_reader/layout/layout_types.dart';
import 'package:paper_book_reader/theme/book_theme.dart';

PageLayout page(int index) => PageLayout(
        pageIndex: index,
        startOffset: index * 10,
        endOffset: (index + 1) * 10,
        isFirstPage: index == 0,
        isLastPage: index == 2,
        images: const [],
        lines: [
          LineBox(
              text: '页',
              startOffset: index * 10,
              endOffset: (index + 1) * 10,
              x: 20,
              y: 30,
              width: 10,
              height: 20,
              blockIndex: 0,
              isFirstLineOfBlock: true,
              isLastLineOfBlock: true)
        ]);

void main() {
  test('横屏按连续页配对，保留奇数尾页及字符位置', () {
    expect(isBookSpread(const Size(900, 500)), isTrue);
    expect(isBookSpread(const Size(400, 800)), isFalse);
    expect(bookPageSize(const Size(900, 500)), const Size(450, 500));
    expect(bookFrameWidth(const Size(900, 500)), 775);
    expect(bookFrameWidth(const Size(500, 900)), 500);
    expect(bookPageSize(Size(bookFrameWidth(const Size(900, 500)), 500)),
        const Size(387.5, 500));
    final spreads = pairBookPages([page(0), page(1), page(2)], 450);
    expect(spreads.length, 2);
    expect(spreads.first.lines.map((l) => l.x), [20, 470]);
    expect(spreads.first.endOffset, 20);
    expect(spreads.last.startOffset, 20);
    expect(spreads.last.lines.length, 1);
    expect(spreads.last.isLastPage, isTrue);
  });

  test('手机横屏：双页书框铺满宽度，页边距按高度收紧', () {
    // 890×340 是手机横屏扣掉状态栏/手势条后的典型安全区。
    const phone = Size(890, 340);
    expect(isBookSpread(phone), isTrue);
    expect(isCompactLandscape(phone), isTrue);
    // 不再按 height*1.55 收成 527 宽、两侧各空 180：整屏宽度都归书框。
    expect(bookFrameWidth(phone), 890);
    expect(bookFrameSize(phone), const Size(890, 340));
    final compact = readerPageMargin(PageMargin.standard, phone);
    expect(compact.top, lessThan(72));
    expect(compact.bottom, lessThan(70));
    expect(compact.inner, 32);
    expect(compact.outer, 32);
    // 每页正文区比旧布局（左右各 42）宽一截
    expect(compact.inner, lessThan(42));
  });

  test('平板/桌面横屏与竖屏页边距保持原值', () {
    // 900×500 不是手机横屏：仍按 height*1.55 收窄，边距 72/70/42。
    const tablet = Size(900, 500);
    expect(isCompactLandscape(tablet), isFalse);
    expect(bookFrameWidth(tablet), 775);
    final spread = readerPageMargin(PageMargin.standard, const Size(775, 500));
    expect(spread.top, 72);
    expect(spread.bottom, 70);
    expect(spread.inner, 42);
    // 竖屏单页：宽度不到 760+边距，不额外加左右边距。
    const portrait = Size(390, 844);
    final single = readerPageMargin(PageMargin.standard, portrait);
    expect(single.top, 72);
    expect(single.bottom, 70);
    expect(single.inner, 40);
    expect(single.outer, 32);
  });
}
