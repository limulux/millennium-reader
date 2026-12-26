import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/features/library/reading_deck.dart';
import 'package:paper_book_reader/library/reader_library.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';

LibraryBook _entry(int id, String title,
        {bool progressed = false, double chars = 0}) =>
    LibraryBook(
      BookData(
        id: id,
        title: title,
        author: '作者$id',
        totalChars: chars.round(),
        hasReadingProgress: progressed,
        lastReadChapter: 2,
        lastReadOffset: (chars * 0.4).round(),
      ),
      const <ChapterData>[
        ChapterData(index: 0, title: '第一章', content: '正文'),
        ChapterData(index: 1, title: '第二章', content: '正文'),
        ChapterData(index: 2, title: '第三章', content: '正文'),
      ],
    );

void main() {
  final items = <LibraryBook>[
    _entry(1, '甲书', progressed: true, chars: 100000),
    _entry(2, '乙书', progressed: true, chars: 200000),
    _entry(3, '丙书', chars: 300000),
  ];

  Widget host({ValueChanged<LibraryBook>? onOpen}) => MaterialApp(
        theme: ThemeData(
          useMaterial3: true,
          extensions: const <ThemeExtension<dynamic>>[BookTheme.standard],
        ),
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 350,
              child: ReadingDeck(
                items: items,
                progressOf: (e) => e.book.hasReadingProgress ? 0.4 : 0,
                onOpen: onOpen ?? (_) {},
                coverKey: GlobalKey(),
              ),
            ),
          ),
        ),
      );

  testWidgets('续读卡片堆叠：点按打开当前书，上滑切到下一本，下滑切回', (tester) async {
    LibraryBook? opened;
    await tester.pumpWidget(host(onOpen: (e) => opened = e));
    await tester.pump();

    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 1);

    // 向上滑：甲 -> 乙
    await tester.drag(find.byType(ReadingDeck), const Offset(0, -120));
    await tester.pumpAndSettle();
    opened = null;
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 2);

    // 向下滑：乙 -> 甲
    await tester.drag(find.byType(ReadingDeck), const Offset(0, 120));
    await tester.pumpAndSettle();
    opened = null;
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 1);

    // 从第一本往下滑：循环到最后一本 丙
    await tester.drag(find.byType(ReadingDeck), const Offset(0, 120));
    await tester.pumpAndSettle();
    opened = null;
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 3);
  });

  testWidgets('只有一本书时上下滑动不切换', (tester) async {
    LibraryBook? opened;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        extensions: const <ThemeExtension<dynamic>>[BookTheme.standard],
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 350,
            child: ReadingDeck(
              items: <LibraryBook>[_entry(1, '孤本', progressed: true)],
              progressOf: (_) => 0.5,
              onOpen: (e) => opened = e,
              coverKey: GlobalKey(),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.drag(find.byType(ReadingDeck), const Offset(0, -130));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 1);
  });

  testWidgets('横屏紧凑模式：总高 66、信息仍在，上下滑动切换多本照旧', (tester) async {
    LibraryBook? opened;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(
        useMaterial3: true,
        extensions: const <ThemeExtension<dynamic>>[BookTheme.standard],
      ),
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 500,
            child: ReadingDeck(
              compact: true,
              items: items,
              progressOf: (e) => e.book.hasReadingProgress ? 0.4 : 0,
              onOpen: (e) => opened = e,
              coverKey: GlobalKey(),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();

    // 紧凑卡：60 + 3×2 = 66dp（竖屏 124dp）。
    expect(tester.getSize(find.byType(ReadingDeck)).height, 66);
    // 关键信息都还在：标签 / 书名 / 章节 / 进度。
    expect(find.text('继续阅读'), findsWidgets);
    expect(find.text('甲书'), findsWidgets);
    expect(find.textContaining('第 3 章'), findsWidgets);
    expect(find.textContaining('已读 40%'), findsWidgets);
    expect(tester.takeException(), isNull);

    // 点按打开当前书。
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 1);

    // 上滑 → 乙（短距离也能切换：阈值仍按卡高折算）。
    await tester.drag(find.byType(ReadingDeck), const Offset(0, -80));
    await tester.pumpAndSettle();
    opened = null;
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 2);

    // 下滑 → 甲。
    await tester.drag(find.byType(ReadingDeck), const Offset(0, 80));
    await tester.pumpAndSettle();
    opened = null;
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 1);
  });
}
