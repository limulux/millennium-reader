import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/features/reader/reader_preferences.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuietFlags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(
        sound: false,
        haptic: false,
        ambience: false,
        lighting: false,
      );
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
  testWidgets('续读、跨章和目录跳转保存章节位置', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const chapters = [
      ChapterData(index: 0, title: '第一章', content: '春天到了。'),
      ChapterData(index: 1, title: '第二章', content: '雨落在窗前。'),
      ChapterData(index: 2, title: '第三章', content: '夜色渐深。'),
    ];
    final positions = <int>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        debugFlagsProvider.overrideWith(_QuietFlags.new),
        audioServiceProvider.overrideWith((ref) => _QuietAudio()),
      ],
      child: MaterialApp(
        theme: ThemeData(extensions: const [BookTheme.standard]),
        home: ReaderScreen(
          book: const BookData(
              id: 1, title: '测试', author: '作者', lastReadChapter: 1),
          chapter: chapters.first,
          chapters: chapters,
          onPositionChanged: (chapter, offset, page) => positions.add(chapter),
        ),
      ),
    ));
    await tester.pump();
    expect(positions.last, 1);
    await tester.tap(find.byTooltip('下一页'));
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 30));
    }
    expect(positions.last, 2);
    await tester.tap(find.byTooltip('目录'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('第一章'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(positions.last, 0);
    await tester.tap(find.byTooltip('阅读设置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('阅读设置'), findsOneWidget);
    await tester.tap(find.text('夜读'));
    await tester.pump();
    expect(find.text('夜读'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt('reader.preferences.v1.tone'), PaperTone.night.index);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
