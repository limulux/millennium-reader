import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/listen/listen_screen.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/listen/listen_controller.dart';
import 'package:paper_book_reader/listen/listen_settings.dart';
import 'package:paper_book_reader/listen/script.dart';
import 'package:paper_book_reader/listen/script_builder.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:paper_book_reader/tts/speech_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_speech_engine.dart';

const List<ChapterData> _chapters = [
  ChapterData(
      index: 0,
      title: '第一章',
      content: '第一章\n'
          '清晨的街道很安静。\n'
          '「今天一定要找到书。」\n'
          '多莉叹了口气。\n'
          '「你又在说什么傻话？」\n'
          '（今晚要去图书馆。）\n'),
  ChapterData(
      index: 1,
      title: '第二章',
      content: '第二章\n'
          '「没有书可不行。」\n'),
];

const BookData _book = BookData(
    id: 77, title: '听书测试书', author: '作者', totalChars: 200);

ListenSettings _seedSettings() => ListenSettings(
      roles: const [
        ListenRole(id: narratorId, name: '旁白', order: 0),
        ListenRole(id: 'role_a', name: '梅茵', gender: RoleGender.female, order: 1),
      ],
      voices: {
        'role_a': voiceFromPreset('bright_female'),
      },
      rules: const [
        FeatureRule(id: 'quote', left: '「', right: '」', roleId: 'role_a'),
      ],
    );

Future<ListenController> _readyController(FakeSpeechEngine fake,
    {String bookId = '77', bool seed = true}) async {
  if (seed) {
    await const ListenSettingsStore().save(bookId, _seedSettings());
  }
  final c = ListenController(
    bookId: bookId,
    chapterTitles: _chapters.map((c) => c.title).toList(growable: false),
    chapterContents: _chapters.map((c) => c.content).toList(growable: false),
    engine: fake,
  );
  await c.initialize();
  return c;
}

Future<void> _pumpScreen(
    WidgetTester tester, FakeSpeechEngine fake, ListenController c) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  await tester.pumpWidget(ProviderScope(
    overrides: [speechEngineProvider.overrideWithValue(fake)],
    child: MaterialApp(
      theme: ThemeData(extensions: const [BookTheme.standard]),
      home: ListenScreen(book: _book, chapters: _chapters, controller: c),
    ),
  ));
  await tester.pump();
}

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
  Future<void> stopAmbience() async {}
  @override
  Future<void> dispose() async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('听书界面：待机 → 播放 → 字幕逐句高亮、换角色停顿后切到下一句', (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _readyController(fake);
    addTearDown(c.dispose);
    await _pumpScreen(tester, fake, c);

    expect(tester.takeException(), isNull);
    expect(find.text('听 书 模 式'), findsOneWidget);
    expect(find.text('听书测试书'), findsOneWidget);
    expect(find.text('待机'), findsOneWidget);
    expect(find.byKey(const ValueKey('listen-dial')), findsOneWidget);
    expect(find.byKey(const ValueKey('listen-subtitle-current')), findsOneWidget);
    expect(find.text('第 1 章 · 第一章'), findsOneWidget);
    expect(find.text('1 / ${c.lineCount}'), findsOneWidget);
    expect(find.text('声线 · 分角色'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('listen-play-toggle')));
    await tester.pump();
    expect(c.playing, isTrue);
    expect(fake.requests, hasLength(1));
    expect(fake.requests.last.text, '第一章');
    expect(find.text('分角色播放'), findsOneWidget);

    fake.startLast();
    await tester.pump();
    fake.completeLast();
    await tester.pump();
    await tester.pump(
        const Duration(milliseconds: ListenController.sameSpeakerGapMs + 20));
    expect(c.cursor, 1);

    fake.startLast();
    await tester.pump();
    fake.completeLast();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(c.cursor, 1, reason: '换人停顿期间还在上一句');
    await tester.pump(
        const Duration(milliseconds: ListenController.crossSpeakerGapMs + 20));
    expect(c.cursor, 2);
    expect(find.text('梅茵'), findsWidgets);
    expect(find.text('「今天一定要找到书。」'), findsOneWidget);
    expect(find.text('3 / ${c.lineCount}'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('listen-play-toggle')));
    await tester.pump();
    expect(c.playing, isFalse);
    expect(find.text('待机'), findsOneWidget);
  });

  testWidgets('播放器点句匹配：自动建议特征、实时句数预览、绑定角色全书换声；只改这一句与恢复',
      (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _readyController(fake);
    addTearDown(c.dispose);
    await _pumpScreen(tester, fake, c);

    // 旁白句也可以直接点开做匹配，不再提示「旁白句不能改」
    await c.seekToLine(0);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('listen-subtitle-current')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listen-cast-sheet')), findsOneWidget);
    expect(find.text('这句话用谁的声音？'), findsOneWidget);
    expect(find.textContaining('旁白句由旁白声线朗读'), findsNothing);

    // 选本章其它句子 → 选第 3 句（引号句），自动预填「」与命中数
    await tester.ensureVisible(
        find.byKey(const ValueKey('listen-match-other-line')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('listen-match-other-line')));
    await tester.pumpAndSettle();
    final matchScroll = find
        .descendant(
            of: find.byKey(const ValueKey('listen-match-list')),
            matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('listen-match-line-2')), 100,
        scrollable: matchScroll);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('listen-match-line-2')));
    await tester.pumpAndSettle();
    // 滚回列表顶部，让顶部的左右符号输入框重新构建出来
    tester.state<ScrollableState>(matchScroll).position.jumpTo(0);
    await tester.pumpAndSettle();
    expect(find.text('「今天一定要找到书。」'), findsWidgets);
    final leftField = tester.widget<TextField>(
        find.byKey(const ValueKey('listen-match-left')));
    expect(leftField.controller!.text, '「');
    expect(find.textContaining('本书约有 3 句'), findsOneWidget);

    // 改绑到旁白角色 → 保存特征规则 → 所有引号句变成旁白
    final roleChip = find.byKey(const ValueKey('listen-match-role-$narratorId'));
    await tester.scrollUntilVisible(roleChip, 120, scrollable: matchScroll);
    await tester.pumpAndSettle();
    await tester.tap(roleChip);
    await tester.pump();
    final saveRule = find.byKey(const ValueKey('listen-match-save-rule'));
    await tester.scrollUntilVisible(saveRule, 80, scrollable: matchScroll);
    await tester.pumpAndSettle();
    await tester.tap(saveRule);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listen-cast-sheet')), findsNothing);
    expect(c.effectiveSpeaker(2), narratorId);
    expect(c.settings.rules.single.roleId, narratorId);

    // 再把「」规则改回梅茵（通过声线台或直接 saveFeatureRule 模拟外部已建角色）
    await c.saveFeatureRule(left: '「', right: '」', roleId: 'role_a');

    // 只改这一句：压过特征规则；恢复后回到特征
    await c.seekToLine(2);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('listen-subtitle-current')));
    await tester.pumpAndSettle();
    final sheetScroll = find
        .descendant(
            of: find.byKey(const ValueKey('listen-match-list')),
            matching: find.byType(Scrollable))
        .first;
    final pickNarrator = find.byKey(const ValueKey('listen-pick-narrator'));
    await tester.scrollUntilVisible(pickNarrator, 160, scrollable: sheetScroll);
    await tester.pumpAndSettle();
    await tester.tap(pickNarrator);
    await tester.pumpAndSettle();
    expect(c.isOverridden(2), isTrue);
    expect(c.effectiveSpeaker(2), narratorId);

    await tester.tap(find.byKey(const ValueKey('listen-subtitle-current')));
    await tester.pumpAndSettle();
    final restore = find.byKey(const ValueKey('listen-pick-restore'));
    await tester.scrollUntilVisible(restore, 160, scrollable: sheetScroll);
    await tester.pumpAndSettle();
    await tester.tap(restore);
    await tester.pumpAndSettle();
    expect(c.isOverridden(2), isFalse);
    expect(c.effectiveSpeaker(2), 'role_a');
  });

  testWidgets('匹配面板当场新建角色 + 从正文框选文字提取括号特征并保存', (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _readyController(fake, seed: false);
    addTearDown(c.dispose);
    await _pumpScreen(tester, fake, c);
    expect(c.lines.every((s) => s.speakerId == narratorId), isTrue,
        reason: '没建规则时全部旁白');

    await c.seekToLine(1);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('listen-subtitle-current')));
    await tester.pumpAndSettle();

    // 从正文框选：选中（今晚要去图书馆。）
    await tester.ensureVisible(
        find.byKey(const ValueKey('listen-match-from-selection')));
    await tester.tap(find.byKey(const ValueKey('listen-match-from-selection')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listen-selection-sheet')), findsOneWidget);

    final text = c.chapterContents[0];
    final start = text.indexOf('（今晚要去图书馆。）');
    final sel = tester.widget<SelectableText>(
        find.byKey(const ValueKey('listen-selection-text')));
    sel.onSelectionChanged!(
        TextSelection(baseOffset: start, extentOffset: start + 11),
        SelectionChangedCause.longPress);
    await tester.pump();
    expect(find.textContaining('识别出：左「（」 右「）」'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('listen-selection-use')));
    await tester.pumpAndSettle();

    // 回到匹配面板，左右框已填好（，）并统计到 1 句
    expect(find.textContaining('本书约有 1 句'), findsOneWidget);

    // 当场新建角色「心声」
    await tester.tap(find.byKey(const ValueKey('listen-match-new-role')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('listen-match-new-name')), '心声');
    await tester.tap(
        find.byKey(const ValueKey('listen-match-new-preset-gentle_female')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('listen-match-create-role')));
    await tester.pumpAndSettle();

    final created = c.settings.roles.last;
    expect(created.name, '心声');
    expect(c.roleVoice(created.id).presetId, 'gentle_female');

    await tester.tap(find.byKey(const ValueKey('listen-match-save-rule')));
    await tester.pumpAndSettle();

    final heartIdx =
        c.lines.indexWhere((s) => s.text.contains('今晚要去图书馆'));
    expect(heartIdx, greaterThan(0));
    expect(c.effectiveSpeaker(heartIdx), created.id);
    expect(c.lines[heartIdx].text, '今晚要去图书馆。');
  });

  testWidgets('声线台：分角色开关、新建角色与预设档位、改名、删除、滑杆与试听', (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _readyController(fake);
    addTearDown(c.dispose);
    await _pumpScreen(tester, fake, c);

    await tester.tap(find.byKey(const ValueKey('listen-voice')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('listen-voice-sheet'));
    expect(sheet, findsOneWidget);
    expect(find.byKey(const ValueKey('listen-ai-review-card')), findsNothing,
        reason: 'AI 复核已删除');

    final castSwitch = find.byKey(const ValueKey('listen-cast-switch'));
    expect(tester.widget<Switch>(castSwitch).value, isTrue);
    await tester.tap(castSwitch);
    await tester.pump();
    expect(c.settings.castEnabled, isFalse);
    await tester.tap(castSwitch);
    await tester.pump();
    expect(c.settings.castEnabled, isTrue);

    final pitch = find.byKey(const ValueKey('listen-pitch-$narratorId'));
    tester.widget<Slider>(pitch).onChanged!(1.4);
    await tester.pump();
    expect(c.roleVoice(narratorId).presetId, 'custom');

    // 新建角色
    await tester.tap(find.byKey(const ValueKey('listen-add-role')));
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('listen-new-role-name')), '医生');
    await tester.tap(
        find.byKey(const ValueKey('listen-new-role-preset-deep_male')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('listen-new-role-confirm')));
    await tester.pumpAndSettle();

    final doctor = c.settings.roles.lastWhere((r) => r.name == '医生');
    expect(c.roleVoice(doctor.id).pitch, closeTo(.8, .001));
    expect(c.roleVoice(doctor.id).cloudVoiceId, 'edge:zh-CN-YunjianNeural');

    final scrollable = find
        .descendant(of: sheet, matching: find.byType(Scrollable))
        .first;
    // 选预设 bright_female → 音高 1.16、云端晓伊
    final preset = find.byKey(ValueKey('listen-preset-${doctor.id}-bright_female'));
    await tester.scrollUntilVisible(preset, 80, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(preset);
    await tester.pump();
    expect(c.roleVoice(doctor.id).presetId, 'bright_female');
    expect(c.roleVoice(doctor.id).pitch, closeTo(1.16, .001));

    // 试听
    final preview = find.byKey(ValueKey('listen-preview-${doctor.id}'));
    await tester.scrollUntilVisible(preview, 60, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pump();
    expect(c.previewingRoleId, doctor.id);
    expect(fake.requests.last.text, '我是医生，请听我的声音。');

    // 关闭浮层不打断试听
    await tester.tap(find.byKey(const ValueKey('listen-sheet-close')));
    await tester.pumpAndSettle();
    expect(c.previewing, isTrue);
    fake.completeLast();
    await tester.pump();
    expect(c.previewing, isFalse);

    // 重开改名与删除
    await tester.tap(find.byKey(const ValueKey('listen-voice')));
    await tester.pumpAndSettle();
    final scrollable2 = find
        .descendant(
            of: find.byKey(const ValueKey('listen-voice-sheet')),
            matching: find.byType(Scrollable))
        .first;
    final renameBtn = find.byKey(ValueKey('listen-role-rename-${doctor.id}'));
    await tester.scrollUntilVisible(renameBtn, 120, scrollable: scrollable2);
    await tester.pumpAndSettle();
    await tester.tap(renameBtn);
    await tester.pumpAndSettle();
    await tester.enterText(
        find.byKey(const ValueKey('listen-rename-input')), '老医生');
    await tester.tap(find.byKey(const ValueKey('listen-rename-confirm')));
    await tester.pumpAndSettle();
    expect(c.displayNameForRole(doctor.id), '老医生');

    final delBtn = find.byKey(ValueKey('listen-role-delete-${doctor.id}'));
    await tester.scrollUntilVisible(delBtn, 80, scrollable: scrollable2);
    await tester.pumpAndSettle();
    await tester.tap(delBtn);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('listen-delete-role-confirm')));
    await tester.pumpAndSettle();
    expect(c.settings.roleById(doctor.id), isNull);
  });

  testWidgets('特征规则管理：快捷括号建规则、启停、改归属角色、删除；跨书复制弹窗可打开',
      (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _readyController(fake);
    addTearDown(c.dispose);
    // 另一本书存过角色与规则
    await const ListenSettingsStore().save('other-book', const ListenSettings(
      roles: [
        ListenRole(id: narratorId, name: '旁白', order: 0),
        ListenRole(id: 'x', name: '系统', order: 1),
      ],
      rules: [FeatureRule(id: 'sx', left: '系统：', roleId: 'x')],
    ));

    await _pumpScreen(tester, fake, c);
    await tester.tap(find.byKey(const ValueKey('listen-voice')));
    await tester.pumpAndSettle();
    final openRules = find.byKey(const ValueKey('listen-open-rules'));
    await tester.ensureVisible(openRules);
    await tester.pumpAndSettle();
    await tester.tap(openRules);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listen-rules-sheet')), findsOneWidget);

    // 点快捷【】→ 规则编辑器 → 选梅茵 → 保存
    await tester.tap(find.byKey(const ValueKey('listen-quick-pair-【】')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listen-rule-editor')), findsOneWidget);
    await tester.tap(
        find.byKey(const ValueKey('listen-rule-role-chip-role_a')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('listen-rule-save')));
    await tester.pumpAndSettle();

    expect(c.settings.rules.any((r) => r.left == '【' && r.roleId == 'role_a'),
        isTrue);
    final added = c.settings.rules.firstWhere((r) => r.left == '【');
    expect(find.byKey(ValueKey('listen-rule-${added.id}')), findsNothing,
        reason: '卡片本身无单独 key，用内部控件 key 校验');

    final sw = find.byKey(ValueKey('listen-rule-switch-${added.id}'));
    await tester.ensureVisible(sw);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(sw).value, isTrue);
    await tester.tap(sw);
    await tester.pumpAndSettle();
    expect(c.settings.rules.firstWhere((r) => r.id == added.id).enabled, isFalse);

    // 跨书复制
    final copyBtn = find.byKey(const ValueKey('listen-copy-cast'));
    await tester.ensureVisible(copyBtn);
    await tester.pumpAndSettle();
    await tester.tap(copyBtn);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listen-copy-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('listen-copy-book-other-book')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('listen-copy-confirm')));
    await tester.pumpAndSettle();
    expect(c.settings.roles.any((r) => r.name == '系统'), isTrue);
    expect(c.settings.rules.any((r) => r.left == '系统：'), isTrue);

    final delBtn = find.byKey(ValueKey('listen-rule-delete-${added.id}'));
    await tester.ensureVisible(delBtn);
    await tester.pumpAndSettle();
    await tester.tap(delBtn);
    await tester.pumpAndSettle();
    expect(c.settings.rules.any((r) => r.id == added.id), isFalse);
  });

  testWidgets('旋钮、目录浮层换台', (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _readyController(fake);
    addTearDown(c.dispose);
    await _pumpScreen(tester, fake, c);

    await tester.tap(find.byKey(const ValueKey('listen-knob-rate')));
    await tester.pump();
    expect(c.settings.rate, closeTo(1.25, .001));

    await tester.tap(find.byKey(const ValueKey('listen-knob-timer')));
    await tester.pump();
    expect(c.sleepMinutes, 15);

    await tester.tap(find.byKey(const ValueKey('listen-contents')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('listen-contents-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('listen-chapter-1')));
    await tester.pumpAndSettle();
    expect(c.currentChapter, 1);
  });

  testWidgets('引擎不可用：字幕窗显示原因与重试；装好语音恢复后开播', (tester) async {
    final badFake = FakeSpeechEngine(
        snapshot: const TtsSnapshot.unsupported('本平台没有系统语音'));
    final cBad = await _readyController(badFake, bookId: '77-bad');
    addTearDown(cBad.dispose);
    await _pumpScreen(tester, badFake, cBad);
    expect(find.text('无语音'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('listen-tts-retry')));
    await tester.pump();
    await tester.pump();
    expect(cBad.engineProblem, isTrue, reason: '仍是不可用快照时不恢复');
    badFake.snapshot = FakeSpeechEngine.readySnapshot;
    await tester.tap(find.byKey(const ValueKey('listen-tts-retry')));
    await tester.pump();
    await tester.pump();
    expect(cBad.engineProblem, isFalse);
  });

  testWidgets('阅读页耳机进听书，返回时阅读页与外部进度同步到听到的句子', (tester) async {
    final fake = FakeSpeechEngine();
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final longNarration = List.filled(
            22, '木制的书架沿墙排开，晨光从高窗落在书脊上，尘埃慢慢飘着。')
        .join();
    final chapters = [
      ChapterData(
          index: 0,
          title: '第一章',
          content: '第一章\n$longNarration\n'
              '「可是，家里没有书呀。」\n'
              '「你又在说什么傻话？」\n'),
      const ChapterData(
          index: 1, title: '第二章', content: '第二章\n「没有书可不行。」\n'),
    ];
    final positions = <(int, int, int)>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [
        debugFlagsProvider.overrideWith(_QuietFlags.new),
        audioServiceProvider.overrideWith((ref) => _QuietAudio()),
        speechEngineProvider.overrideWithValue(fake),
      ],
      child: MaterialApp(
        theme: ThemeData(extensions: const [BookTheme.standard]),
        home: ReaderScreen(
          book: _book,
          chapter: chapters.first,
          chapters: chapters,
          onPositionChanged: (chapter, offset, page) =>
              positions.add((chapter, offset, page)),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('reader-listen-button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('听 书 模 式'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('listen-play-toggle')));
    await tester.pump();
    expect(fake.requests, hasLength(1));
    expect(fake.requests.last.text, '第一章');

    for (var guard = 0;
        guard < 60 && fake.requests.last.text != '可是，家里没有书呀。';
        guard++) {
      fake.startLast();
      await tester.pump();
      fake.completeLast();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));
    }
    expect(fake.requests.last.text, '可是，家里没有书呀。');

    await tester.tap(find.byKey(const ValueKey('listen-back')));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('听 书 模 式'), findsNothing);
    final expected = buildFeatureScript(
            [chapters.first.content], const ListenSettings())
        .chapters
        .first
        .segments
        .firstWhere((s) => s.text == '可是，家里没有书呀。')
        .start;
    expect(positions.any((p) => p.$1 == 0 && p.$2 == expected), isTrue);
    expect(positions.last.$1, 0);
    expect(positions.last.$3, greaterThan(0));

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('云端声线台：默认云端试听带兜底声线、切来源；云端失败降级提示', (tester) async {
    final fake =
        FakeSpeechEngine(snapshot: FakeSpeechEngine.cloudReadySnapshot);
    final c = await _readyController(fake, bookId: '77-cloud');
    addTearDown(c.dispose);
    await _pumpScreen(tester, fake, c);
    expect(c.effectiveVoiceSource, VoiceSource.cloud);

    await tester.tap(find.byKey(const ValueKey('listen-voice')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('listen-voice-sheet'));
    expect(find.byKey(const ValueKey('listen-source-cloud')), findsOneWidget);
    expect(find.byKey(const ValueKey('listen-source-system')), findsOneWidget);

    final scrollable = find
        .descendant(of: sheet, matching: find.byType(Scrollable))
        .first;
    final preview = find.byKey(const ValueKey('listen-preview-$narratorId'));
    await tester.scrollUntilVisible(preview, 60, scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(preview);
    await tester.pump();
    expect(fake.requests.last.voiceId, 'edge:zh-CN-YunyangNeural');
    expect(fake.requests.last.fallbackVoiceId, 'zh-male');
    fake.completeLast();
    await tester.pump();

    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('listen-source-system')), -60,
        scrollable: scrollable);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('listen-source-system')));
    await tester.pumpAndSettle();
    expect(c.settings.voiceSource, VoiceSource.system);
    await tester.tap(find.byKey(const ValueKey('listen-sheet-close')));
    await tester.pumpAndSettle();

    // 切回云端触发降级提示
    await c.setVoiceSource(VoiceSource.cloud);
    await c.play();
    fake.startLast(fallback: true);
    await tester.pump();
    expect(c.fallbackActive, isTrue);
    expect(find.byKey(const ValueKey('listen-fallback-footer')), findsOneWidget);
    await c.pause();
  });
}
