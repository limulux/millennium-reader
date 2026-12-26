import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/library/reading_deck.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/features/reader/reader_settings_sheet.dart';
import 'package:paper_book_reader/library/reader_library.dart';
import 'package:paper_book_reader/main.dart' show desktopScrollBehavior;
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuietFlags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(
      sound: false, haptic: false, ambience: false, lighting: false);
}

class _QuietAudio extends AudioService {
  @override
  Future<void> init() async {}

  @override
  Future<void> enterReader(DebugFlags flags) async {}

  @override
  Future<void> dispose() async {}
}

Future<ProviderContainer> _pumpReader(
  WidgetTester tester,
  List<int> pages, {
  Map<String, Object> prefs = const <String, Object>{},
}) async {
  SharedPreferences.setMockInitialValues(prefs);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(400, 800);
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    debugFlagsProvider.overrideWith(_QuietFlags.new),
    audioServiceProvider.overrideWith((ref) => _QuietAudio()),
  ]);
  addTearDown(container.dispose);
  final chapter = ChapterData(
    index: 0,
    title: '测试',
    content: List.filled(400, '窗前的纸页安静地展开，夜色慢慢落下来。').join('\n'),
  );
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      theme: ThemeData(extensions: const [BookTheme.standard]),
      home: ReaderScreen(
        book: const BookData(id: 1, title: '书', author: '作者'),
        chapter: chapter,
        onPositionChanged: (chapter, offset, page) => pages.add(page),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 100));
  return container;
}

LibraryBook _entry(int id, String title, {bool progressed = false}) =>
    LibraryBook(
      BookData(
        id: id,
        title: title,
        author: '作者$id',
        totalChars: 100000,
        hasReadingProgress: progressed,
        lastReadChapter: 2,
        lastReadOffset: 40000,
      ),
      const <ChapterData>[
        ChapterData(index: 0, title: '第一章', content: '正文'),
        ChapterData(index: 1, title: '第二章', content: '正文'),
        ChapterData(index: 2, title: '第三章', content: '正文'),
      ],
    );

void main() {
  testWidgets('桌面键盘翻页：→/PageDown 下一页，←/PageUp 上一页；长按不连翻；其它键不抢',
      (tester) async {
    final pages = <int>[];
    await _pumpReader(tester, pages, prefs: {
      'reader.preferences.v1.motion': false,
    });
    expect(pages.last, 0);

    // → 下一页
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(pages.last, 1, reason: '→ 应翻到下一页');

    // PageDown 下一页
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    expect(pages.last, 2);

    // 再 PageDown 下一页
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.pump();
    expect(pages.last, 3);

    // ← 上一页
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(pages.last, 2);

    // PageUp 上一页
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageUp);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageUp);
    await tester.pump();
    expect(pages.last, 1);

    // 长按重复（KeyRepeatEvent）只消费、不连翻
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(pages.last, 0);
    final repeatHandled =
        await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowLeft);
    await tester.pump();
    expect(repeatHandled, isTrue);
    expect(pages.last, 0, reason: '长按重复不应继续翻页');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);

    // 普通字符键不抢
    final other = await tester.sendKeyDownEvent(LogicalKeyboardKey.keyA);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.keyA);
    expect(other, isFalse);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('桌面鼠标滚轮翻页：向下滚下一页、向上滚上一页，小抖动不翻页', (tester) async {
    final pages = <int>[];
    await _pumpReader(tester, pages, prefs: {
      'reader.preferences.v1.motion': false,
    });
    expect(pages.last, 0);

    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(const Offset(200, 400));

    // 很小的滚动量不翻页
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 12)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(pages.last, 0, reason: '小抖动不翻页');

    // 超过阈值：向下滚 → 下一页
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 40)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(pages.last, 1, reason: '向下滚应下一页');

    // 冷却过后再向下滚 → 再下一页
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 40)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(pages.last, 2);

    // 向上滚 → 上一页
    await tester.pump(const Duration(milliseconds: 200));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -40)));
    await tester.pump(const Duration(milliseconds: 200));
    expect(pages.last, 1);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('续读卡滚轮切书：向下滚切到下一本，向上滚切回上一本', (tester) async {
    final items = <LibraryBook>[
      _entry(1, '甲书', progressed: true),
      _entry(2, '乙书', progressed: true),
      _entry(3, '丙书'),
    ];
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

    final center = tester.getCenter(find.byType(ReadingDeck));
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    pointer.hover(center);

    // 向下滚 → 下一本（乙书）
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 44)));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 2, reason: '滚轮向下应切到下一本');

    // 向上滚 → 切回上一本（甲书）
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, -44)));
    await tester.pumpAndSettle();
    opened = null;
    await tester.tap(find.byType(ReadingDeck));
    await tester.pump();
    expect(opened?.book.id, 1, reason: '滚轮向上应切回上一本');
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面端纸纹横条：鼠标按住可拖动、滚轮可横向滑动', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 1000);
    addTearDown(tester.view.reset);
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        // 与桌面版 main.dart 相同的滚动行为：mouse 也在 dragDevices 里。
        scrollBehavior: desktopScrollBehavior,
        home: const Scaffold(body: ReaderSettingsSheet()),
      ),
    ));
    await tester.pump();

    final list = find.byKey(const ValueKey('paper-texture-list'));
    expect(list, findsOneWidget, reason: '纸张质感应有一行横向纸纹条');
    final scrollable =
        find.descendant(of: list, matching: find.byType(Scrollable));
    ScrollPosition pos() => tester.state<ScrollableState>(scrollable).position;
    expect(pos().maxScrollExtent, greaterThan(0),
        reason: '12 种纸纹应超出横向视口');

    // 1) 鼠标按住向左拖 → 划到后面的纸纹（默认 ScrollBehavior 这里划不动）
    await tester.drag(list, const Offset(-260, 0),
        kind: PointerDeviceKind.mouse);
    await tester.pumpAndSettle();
    final afterDrag = pos().pixels;
    expect(afterDrag, greaterThan(100),
        reason: '鼠标按住拖动应能划动横向纸纹条');

    // 2) 鼠标滚轮悬停在纸纹条上 → 纵向滚轮转成横向滑动（不会滚走整个设置页）
    final pointer = TestPointer(9, PointerDeviceKind.mouse);
    pointer.hover(tester.getCenter(list));
    await tester.sendEventToBinding(pointer.scroll(const Offset(0, 60)));
    await tester.pumpAndSettle();
    expect(pos().pixels, greaterThan(afterDrag),
        reason: '滚轮向下应把纸纹条往右划');
    expect(tester.takeException(), isNull);
  });
}
