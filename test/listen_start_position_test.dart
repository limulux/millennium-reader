import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_index_sheet.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:paper_book_reader/tts/speech_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_speech_engine.dart';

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
  Future<void> stopAmbience() async {}
  @override
  Future<void> dispose() async {}
}

Future<void> _pumpReader(
  WidgetTester tester,
  FakeSpeechEngine fake,
  List<ChapterData> chapters,
  List<(int, int, int)> positions,
) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  final total = chapters.fold<int>(0, (n, c) => n + c.content.length);
  final book = BookData(
      id: 91, title: '起点测试', author: '作者', totalChars: total);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      debugFlagsProvider.overrideWith(_QuietFlags.new),
      audioServiceProvider.overrideWith((ref) => _QuietAudio()),
      speechEngineProvider.overrideWithValue(fake),
    ],
    child: MaterialApp(
      theme: ThemeData(extensions: const [BookTheme.standard]),
      home: ReaderScreen(
        book: book,
        chapter: chapters.first,
        chapters: chapters,
        onPositionChanged: (c, o, p) => positions.add((c, o, p)),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _tapNext(WidgetTester tester) async {
  await tester.tap(find.byTooltip('下一页'), warnIfMissed: false);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('同章翻页后进入听书，从当前页开始朗读', (tester) async {
    final fake = FakeSpeechEngine();
    final content = '第一章\n${List.generate(30,
                (i) => '这是第 ${i + 1} 段正文，用来把章节撑成好几页，方便验证翻页起点。')
            .join('\n')}';
    final chapter = ChapterData(index: 0, title: '第一章', content: content);
    final positions = <(int, int, int)>[];
    await _pumpReader(tester, fake, [chapter], positions);

    for (var i = 0; i < 3; i++) {
      await _tapNext(tester);
    }
    expect(positions.last.$2, greaterThan(0));

    await tester.tap(find.byKey(const ValueKey('reader-listen-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('listen-play-toggle')));
    await tester.pump();

    expect(fake.requests, isNotEmpty);
    expect(fake.requests.first.text, isNot('第一章'),
        reason: '进入听书应从当前页开始，而不是固定从第一章第一句开始');
    expect(fake.requests.first.text, contains('第 '));
  });

  testWidgets('跨章后进入听书，从新章开头开始而不是旧章末页', (tester) async {
    final fake = FakeSpeechEngine();
    final first = ChapterData(
      index: 0,
      title: '第一章',
      content: '第一章\n${List.generate(24,
                  (i) => '甲章第 ${i + 1} 段正文，用来把第一章撑成好几页，方便验证跨章之后听书起点。')
              .join('\n')}',
    );
    const second = ChapterData(
      index: 1,
      title: '第二章',
      content: '第二章\n乙章开场第一句，这里应该成为跨章后听书的起点。\n'
          '乙章第二句，紧跟着开场。\n',
    );
    final positions = <(int, int, int)>[];
    await _pumpReader(tester, fake, [first, second], positions);

    // 把第一章翻到末页，再跨到第二章
    for (var i = 0; i < 30; i++) {
      if (positions.isNotEmpty && positions.last.$1 == 1) break;
      await _tapNext(tester);
    }
    expect(positions.last.$1, 1, reason: '应已翻到第二章');

    await tester.tap(find.byKey(const ValueKey('reader-listen-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('listen-play-toggle')));
    await tester.pump();

    expect(fake.requests, isNotEmpty);
    expect(fake.requests.first.text, '第二章',
        reason: '跨章后听书应读新章开头，而不是旧章末页或固定位置');
  });

  testWidgets('目录跳章后进入听书，从所跳章节开始', (tester) async {
    final fake = FakeSpeechEngine();
    const first = ChapterData(
      index: 0,
      title: '第一章',
      content: '第一章\n甲章正文，用来撑起第一章的页数。\n',
    );
    const second = ChapterData(
      index: 1,
      title: '第二章',
      content: '第二章\n乙章开场第一句，目录跳章后应从这里开始朗读。\n',
    );
    final positions = <(int, int, int)>[];
    await _pumpReader(tester, fake, [first, second], positions);

    await tester.tap(find.text('目录'));
    await tester.pumpAndSettle();
    final entry = find
        .descendant(
          of: find.byType(ReaderIndexSheet),
          matching: find.textContaining('第二章'),
        )
        .first;
    await tester.tap(entry);
    await tester.pumpAndSettle();
    expect(positions.last.$1, 1);

    await tester.tap(find.byKey(const ValueKey('reader-listen-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.byKey(const ValueKey('listen-play-toggle')));
    await tester.pump();

    expect(fake.requests, isNotEmpty);
    expect(fake.requests.first.text, '第二章',
        reason: '目录跳章后听书起点应跟随跳转后的章节');
  });
}
