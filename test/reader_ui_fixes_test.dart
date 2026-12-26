import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/library/library_organizer_sheet.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/features/reader/reader_ui.dart';
import 'package:paper_book_reader/library/reading_tools.dart';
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

void main() {
  test('全书进度不会把已读偏移重复计入总字数', () {
    final chapters = [
      ChapterData(index: 0, title: '一', content: '甲' * 100),
      ChapterData(index: 1, title: '二', content: '乙' * 100),
      ChapterData(index: 2, title: '三', content: '丙' * 100),
    ];
    expect(
        estimateReadingProgress(chapters, chapterIndex: 1, offset: 50), .5);
    expect(estimateReadingProgress(chapters, chapterIndex: 0, offset: 0), 0);
    expect(estimateReadingProgress(chapters, chapterIndex: 2, offset: 100), 1);
    // 偏移越界时按章节长度截断，不产生超过 100% 或负进度。
    expect(estimateReadingProgress(chapters, chapterIndex: 1, offset: 999), 2 / 3);
    expect(
        estimateReadingProgress(chapters, chapterIndex: 1, offset: -10), 1 / 3);
    // chapterIndex 是章节的 index 字段，不等于列表下标。
    final sparse = [
      ChapterData(index: 10, title: '十', content: 'a' * 60),
      ChapterData(index: 20, title: '二十', content: 'b' * 40),
    ];
    expect(
        estimateReadingProgress(sparse, chapterIndex: 20, offset: 0), .6);
  });

  test('搜索摘要不会劈开代理对', () {
    final content = '${'😀' * 31}关键词${'😀' * 30}';
    final hits = searchChapters(
        [ChapterData(index: 0, title: '一', content: content)], '关键词');
    expect(hits, hasLength(1));
    expect(hits.first.offset, 62);
    expect(hits.first.label.runes.first, 0x1F600);
    expect(hits.first.label.contains('关键词'), isTrue);
  });

  testWidgets('细进度线在 0% 时轨道仍铺满且填充为 0', (tester) async {
    Widget host(double value) => MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 200,
                child: PaperProgressLine(
                  value: value,
                  track: const Color(0xFF000000),
                  fill: const Color(0xFFFF0000),
                ),
              ),
            ),
          ),
        );
    await tester.pumpWidget(host(.5));
    expect(tester.getSize(find.byType(PaperProgressLine)).width, 200);
    expect(
        tester.getSize(find.byKey(const ValueKey('paper-progress-fill'))).width,
        100);

    await tester.pumpWidget(host(0));
    expect(tester.getSize(find.byType(PaperProgressLine)).width, 200);
    expect(
        tester.getSize(find.byKey(const ValueKey('paper-progress-fill'))).width,
        0);

    await tester.pumpWidget(host(1));
    expect(
        tester.getSize(find.byKey(const ValueKey('paper-progress-fill'))).width,
        200);
  });

  testWidgets('整理书架：收起与放回即时生效，关闭面板不丢改动', (tester) async {
    Set<int>? latest;
    await tester.pumpWidget(MaterialApp(
      theme: ThemeData(extensions: const [BookTheme.standard]),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              await showModalBottomSheet<void>(
                context: context,
                isScrollControlled: true,
                backgroundColor: BookTheme.standard.sheet,
                builder: (_) => LibraryOrganizerSheet(
                  books: const [
                    BookData(id: 1, title: '测试书', author: '作者'),
                  ],
                  archived: const {},
                  onChanged: (next) async => latest = next,
                ),
              );
            },
            child: const Text('打开'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
    expect(find.text('在架 · 1 本'), findsOneWidget);

    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    expect(latest, {1});
    expect(find.text('已收起 · 1 本'), findsOneWidget);
    expect(find.text('放回'), findsOneWidget);

    await tester.tap(find.text('放回'));
    await tester.pumpAndSettle();
    expect(latest, isEmpty);
    expect(find.text('在架 · 1 本'), findsOneWidget);

    // 收起后直接点关闭：改动已经生效并保留，不再需要「保存」。
    await tester.tap(find.text('收起'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('关闭'));
    await tester.pumpAndSettle();
    expect(latest, {1});
  });

  testWidgets('点按分区为 28/44/28，中间收起工具栏且不翻页', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);
    final positions = <int>[];
    const chapters = [
      ChapterData(index: 0, title: '第一章', content: '春天到了。'),
      ChapterData(index: 1, title: '第二章', content: '雨落在窗前。'),
    ];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        debugFlagsProvider.overrideWith(_QuietFlags.new),
        audioServiceProvider.overrideWith((ref) => _QuietAudio()),
      ],
      child: MaterialApp(
        theme: ThemeData(extensions: const [BookTheme.standard]),
        home: ReaderScreen(
          book: const BookData(id: 1, title: '测试', author: '作者'),
          chapter: chapters.first,
          chapters: chapters,
          onPositionChanged: (chapter, offset, page) => positions.add(chapter),
        ),
      ),
    ));
    await tester.pump();
    expect(find.byTooltip('目录'), findsOneWidget);

    // 30% 处落在中间区：收起工具栏，不翻页（旧的 1/3 分区会误判为左区）。
    await tester.tapAt(const Offset(120, 400));
    await tester.pump();
    expect(find.byTooltip('目录'), findsNothing);
    expect(positions.last, 0);

    // 50% 处重新展开工具栏。
    await tester.tapAt(const Offset(200, 400));
    await tester.pump();
    expect(find.byTooltip('目录'), findsOneWidget);

    // 82% 处在右区：翻到下一章。
    await tester.tapAt(const Offset(328, 400));
    for (var i = 0; i < 60; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(positions.last, 1);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
