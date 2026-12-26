import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/render/spread_page_painter.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Flags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(sound: false, haptic: false, ambience: false, lighting: false);
}
class _Audio extends AudioService {
  @override
  Future<void> init() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('横屏双页翻动后旋转保留阅读位置', (tester) async {
    SharedPreferences.setMockInitialValues({'reader.preferences.v1.motion': false});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 500);
    addTearDown(tester.view.reset);
    final offsets = <int>[];
    final chapter = ChapterData(index: 0, title: '测试', content: List.filled(300, '窗前的纸页安静地展开。').join('\n'));
    await tester.pumpWidget(ProviderScope(overrides: [
      debugFlagsProvider.overrideWith(_Flags.new),
      audioServiceProvider.overrideWith((ref) => _Audio()),
    ], child: MaterialApp(theme: ThemeData(extensions: const [BookTheme.standard]),
      home: ReaderScreen(book: const BookData(id: 1, title: '书', author: '作者'),
        chapter: chapter, onPositionChanged: (_, offset, __) => offsets.add(offset)))));
    await tester.pump();
    expect(tester.widgetList<CustomPaint>(find.byType(CustomPaint))
      .any((w) => w.painter is SpreadPagePainter), isTrue);
    await tester.tapAt(const Offset(800, 250));
    await tester.pump();
    final before = offsets.last;
    expect(before, greaterThan(0));
    tester.view.physicalSize = const Size(500, 900);
    await tester.pump();
    await tester.pump();
    expect(offsets.last, lessThanOrEqualTo(before));
    expect(before - offsets.last, lessThan(2000));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('手机横屏（890×340）双页铺满宽度，不再缩在屏幕中间', (tester) async {
    SharedPreferences.setMockInitialValues({'reader.preferences.v1.motion': false});
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(890, 340);
    addTearDown(tester.view.reset);
    final chapter = ChapterData(
        index: 0, title: '测试', content: List.filled(300, '窗前的纸页安静地展开。').join('\n'));
    await tester.pumpWidget(ProviderScope(overrides: [
      debugFlagsProvider.overrideWith(_Flags.new),
      audioServiceProvider.overrideWith((ref) => _Audio()),
    ], child: MaterialApp(
        theme: ThemeData(extensions: const [BookTheme.standard]),
        home: ReaderScreen(
          book: const BookData(id: 2, title: '书', author: '作者'),
          chapter: chapter,
        ))));
    await tester.pump();
    final paint = find.byWidgetPredicate(
        (w) => w is CustomPaint && w.painter is SpreadPagePainter);
    expect(paint, findsOneWidget);
    // 旧布局书框是 340*1.55=527 宽居中；现在应占满 890。
    expect(tester.getSize(paint), const Size(890, 340));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
