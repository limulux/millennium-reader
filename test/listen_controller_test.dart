import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/listen/listen_controller.dart';
import 'package:paper_book_reader/listen/listen_settings.dart';
import 'package:paper_book_reader/listen/script.dart';
import 'package:paper_book_reader/tts/speech_engine.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_speech_engine.dart';

const List<String> _titles = ['序章', '第一章'];
const List<String> _contents = [
  '序章\n'
      '清晨的街道很安静。\n'
      '「今天一定要找到书。」\n'
      '多莉叹了口气。\n'
      '「我知道。」\n'
      '「还有一句。」\n',
  '第一章\n'
      '「没有书可不行。」\n'
      '「我知道。」\n',
];

ListenSettings _seedSettings() => ListenSettings(
      roles: const [
        ListenRole(id: narratorId, name: '旁白', order: 0),
        ListenRole(id: 'role_a', name: '梅茵', gender: RoleGender.female, order: 1),
        ListenRole(id: 'role_b', name: '系统', order: 2),
      ],
      voices: {
        narratorId: voiceFromPreset('steady'),
        'role_a': voiceFromPreset('bright_female'),
        'role_b': voiceFromPreset('system_voice'),
      },
      rules: const [
        FeatureRule(id: 'rule_quote', left: '「', right: '」', roleId: 'role_a'),
        FeatureRule(id: 'rule_sys', left: '系统：', roleId: 'role_b'),
      ],
    );

ListenController _controller(
  FakeSpeechEngine engine, {
  String bookId = 'b1',
  int initialChapter = 0,
  int initialOffset = 0,
  bool autoPlay = false,
  void Function(int chapter, int offset)? onPositionChanged,
}) =>
    ListenController(
      bookId: bookId,
      chapterTitles: _titles,
      chapterContents: _contents,
      engine: engine,
      initialChapter: initialChapter,
      initialOffset: initialOffset,
      autoPlay: autoPlay,
      onPositionChanged: onPositionChanged,
    );

Future<ListenController> _ready(FakeSpeechEngine fake,
    {String bookId = 'b1'}) async {
  await const ListenSettingsStore().save(bookId, _seedSettings());
  final c = _controller(fake, bookId: bookId);
  await c.initialize();
  return c;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('初始化：用户角色 + 特征规则决定说话人，未命中归旁白，按起始偏移定位', (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _ready(fake);
    addTearDown(c.dispose);

    expect(c.analyzing, isFalse);
    expect(c.script, isNotNull);
    expect(c.lines, hasLength(9));
    expect(c.ready, isTrue);
    expect(c.canSpeak, isTrue);
    expect(c.cursor, 0);
    expect(c.currentChapterTitle, '序章');
    expect(c.allRoleIds, [narratorId, 'role_a', 'role_b']);
    expect(c.effectiveSpeaker(0), narratorId);
    expect(c.effectiveSpeaker(1), narratorId);
    expect(c.effectiveSpeaker(2), 'role_a');
    expect(c.effectiveSpeaker(3), narratorId);
    expect(c.effectiveSpeaker(4), 'role_a');
    expect(c.lines[2].speakerId, 'role_a');
    expect(c.lines[2].text, '今天一定要找到书。');
    expect(c.lines[2].displayText, '「今天一定要找到书。」');
    expect(c.displayNameForRole('role_a'), '梅茵');
    expect(c.roleVoice('role_a').presetId, 'bright_female');
    expect(c.roleVoice(narratorId).presetId, 'steady');

    final second =
        _controller(fake, initialChapter: 0, initialOffset: c.lines[2].start + 1);
    addTearDown(second.dispose);
    await second.initialize();
    expect(second.cursor, 2);

    final ch1 = _controller(fake, initialChapter: 1, initialOffset: 0);
    addTearDown(ch1.dispose);
    await ch1.initialize();
    expect(ch1.currentChapter, 1);
    expect(ch1.cursor, ch1.chapterFirstLine(1));

    final overflow = _controller(fake, initialChapter: 0, initialOffset: 99999);
    addTearDown(overflow.dispose);
    await overflow.initialize();
    expect(overflow.currentChapter, 1);
    expect(overflow.cursor, overflow.chapterFirstLine(1));
  });

  testWidgets('播放：默认不猜角色时全走旁白；建特征后按句换声与 30/80ms 句间停顿', (tester) async {
    final fake = FakeSpeechEngine();
    // 不预置任何规则：应该全部是旁白
    final plain = _controller(fake, bookId: 'plain');
    addTearDown(plain.dispose);
    await plain.initialize();
    expect(plain.script!.roles, isEmpty);
    expect(plain.effectiveSpeaker(2), narratorId);

    final c = await _ready(fake);
    addTearDown(c.dispose);
    await c.seekToLine(1);
    await c.play();
    expect(fake.requests, hasLength(1));
    expect(fake.requests.last.text, '清晨的街道很安静。');
    expect(fake.requests.last.voiceId, 'zh-male');
    expect(fake.requests.last.pitch, closeTo(.94, .001));

    fake.startLast();
    await tester.pump();
    expect(c.speaking, isTrue);

    // 旁白 → 梅茵：换人停顿 80ms
    fake.completeLast();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(c.cursor, 1);
    expect(fake.requests, hasLength(1));
    await tester.pump(const Duration(milliseconds: 40));
    expect(c.cursor, 2);
    expect(fake.requests, hasLength(2));
    expect(fake.requests.last.text, '今天一定要找到书。');
    expect(fake.requests.last.voiceId, 'zh-female');
    expect(fake.requests.last.pitch, closeTo(1.16, .001));
    expect(fake.requests.last.rate, closeTo(1.03, .001));

    // 直接跳到梅茵的「我知道。」（idx 4），下一句「还有一句。」也是梅茵：同人停顿 30ms
    await c.seekToLine(4);
    fake.startLast();
    await tester.pump();
    fake.completeLast();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 20));
    expect(c.cursor, 4);
    await tester.pump(const Duration(milliseconds: 15));
    expect(c.cursor, 5);
    expect(fake.requests.last.text, '还有一句。');
  });

  testWidgets('暂停重播当前句；上下句 / seek / 跳章与位置回调', (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _ready(fake);
    addTearDown(c.dispose);

    await c.play();
    fake.startLast();
    await tester.pump();
    await c.pause();
    expect(c.playing, isFalse);
    expect(fake.calls.last, 'stop');
    final spoken = fake.requests.length;

    await c.nextSentence();
    expect(c.cursor, 1);
    expect(fake.requests, hasLength(spoken));
    await c.previousSentence();
    expect(c.cursor, 0);
    await c.previousSentence();
    expect(c.cursor, 0);

    await c.play();
    expect(fake.requests, hasLength(spoken + 1));
    await c.nextSentence();
    expect(c.cursor, 1);
    expect(fake.calls.sublist(fake.calls.length - 2), ['stop', 'speak']);
    expect(fake.requests.last.text, c.lines[1].text);

    await c.jumpToChapter(1);
    expect(c.currentChapter, 1);
    expect(c.cursor, c.chapterFirstLine(1));
    expect(fake.requests.last.text, '第一章');
    expect(c.chapterFirstLine(5), c.lineCount - 1);
  });

  testWidgets('角色 CRUD：新建去重命名、改名不动规则和 override、旁白不可删、删角色清规则与 override',
      (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _ready(fake);
    addTearDown(c.dispose);

    final r1 = await c.addRole('心声', presetId: 'gentle_female');
    final r2 = await c.addRole('心声', presetId: 'gentle_female');
    expect(r1.id, isNot(r2.id));
    expect(r1.name, '心声');
    expect(r2.name, '心声(2)');
    expect(c.roleVoice(r1.id).pitch, closeTo(1.04, .001));
    expect(c.roleVoice(r1.id).cloudVoiceId, 'edge:zh-CN-XiaoyiNeural');

    await c.saveFeatureRule(left: '（', right: '）', roleId: r1.id);
    await c.setOverride(1, r1.id);
    await c.renameRole(r1.id, '内心独白');
    expect(c.settings.roleById(r1.id)!.name, '内心独白');
    expect(c.settings.rules.first.roleId, r1.id);
    expect(c.effectiveSpeaker(1), r1.id);

    await c.renameRole(narratorId, '讲述人');
    expect(c.displayNameForRole(narratorId), '讲述人');

    // 旁白不可删
    await c.deleteRole(narratorId);
    expect(c.settings.roleById(narratorId), isNotNull);

    // 删除角色：规则与 override 一并清理
    await c.deleteRole(r1.id);
    expect(c.settings.roleById(r1.id), isNull);
    expect(c.settings.rules.any((r) => r.roleId == r1.id), isFalse);
    expect(c.isOverridden(1), isFalse);
    expect(c.effectiveSpeaker(1), narratorId);

    // 持久化：新控制器读回角色、改名后的旁白与删除结果
    final c2 = _controller(fake);
    addTearDown(c2.dispose);
    await c2.initialize();
    expect(c2.displayNameForRole(narratorId), '讲述人');
    expect(c2.settings.roleById(r1.id), isNull);
    expect(c2.settings.roleById(r2.id), isNotNull);
    expect(c2.allRoleIds,
        [narratorId, 'role_a', 'role_b', r2.id]);
  });

  testWidgets('特征规则：去重更新、优先级移动、启停、override 最高优先', (tester) async {
    final fake = FakeSpeechEngine();
    await const ListenSettingsStore().save('b-rules', const ListenSettings());
    final c = _controller(fake, bookId: 'b-rules');
    addTearDown(c.dispose);
    await c.initialize();

    // 没规则时全部旁白
    expect(c.lines.every((s) => s.speakerId == narratorId), isTrue);

    final ra = await c.addRole('心声', presetId: 'gentle_female');
    final rb = await c.addRole('耳语', presetId: 'elder');
    final r1 = await c.saveFeatureRule(left: '（', right: '）', roleId: ra.id);
    // 相同 left+right 不新增规则，只改归属
    final r2 = await c.saveFeatureRule(left: '（', right: '）', roleId: rb.id);
    expect(r1.id, r2.id);
    expect(c.settings.rules, hasLength(1));

    // 规则匹配数与预览
    expect(c.matchedLineCount(r2.id), 0, reason: '本文没有圆括号句子');
    expect(c.previewRuleMatchCount('「', '」'), 5);

    await c.saveFeatureRule(left: '（', right: '）', roleId: ra.id);
    expect(c.settings.rules.first.roleId, ra.id);

    // override 压过规则；castEnabled 关掉时规则失效但 override 仍生效
    final ch = _controller(fake, bookId: 'b-ov');
    await const ListenSettingsStore().save(
        'b-ov',
        _seedSettings().copyWith(
          rules: const [
            FeatureRule(id: 'q', left: '「', right: '」', roleId: 'role_a'),
          ],
        ));
    addTearDown(ch.dispose);
    await ch.initialize();
    expect(ch.effectiveSpeaker(2), 'role_a');
    await ch.setOverride(2, narratorId);
    expect(ch.effectiveSpeaker(2), narratorId);
    expect(ch.isOverridden(2), isTrue);
    await ch.setCastEnabled(false);
    expect(ch.effectiveSpeaker(2), narratorId);
    expect(ch.effectiveSpeaker(4), narratorId);
    await ch.clearOverride(2);
    expect(ch.effectiveSpeaker(2), narratorId);

    await c.saveFeatureRule(left: '系统：', right: '', roleId: rb.id);
    expect(c.settings.rules, hasLength(2));
    final sysRule = c.settings.rules.firstWhere((r) => r.left == '系统：');
    expect(sysRule.isPrefix, isTrue);
    await c.setFeatureRuleEnabled(sysRule.id, false);
    expect(c.settings.rules.firstWhere((r) => r.id == sysRule.id).enabled, isFalse);
    await c.removeFeatureRule(sysRule.id);
    expect(c.settings.rules, hasLength(1));

    // 非法规则抛参数错误
    expect(() => c.saveFeatureRule(left: '', right: '', roleId: ra.id),
        throwsArgumentError);
    expect(() => c.saveFeatureRule(left: '（', right: '）', roleId: 'missing'),
        throwsArgumentError);
    expect(rb, isNotNull);
  });

  testWidgets('跨书复制：merge 保留本书角色并映射 id，replace 清空自建角色；override 不跨书复制',
      (tester) async {
    final fake = FakeSpeechEngine();
    await const ListenSettingsStore().save('book-src', const ListenSettings(
      roles: [
        ListenRole(id: narratorId, name: '旁白', order: 0),
        ListenRole(id: 'src_role', name: '系统精灵', gender: RoleGender.female, order: 1),
      ],
      voices: {'src_role': RoleVoice(presetId: 'system_voice', pitch: 1.0, rate: 1.12)},
      overrides: {'0:0': 'src_role'},
      rules: [
        FeatureRule(id: 's1', left: '系统：', roleId: 'src_role'),
        FeatureRule(id: 's2', left: '【', right: '】', roleId: 'src_role'),
      ],
    ));

    final c1 = _controller(fake, bookId: 'book-dst');
    addTearDown(c1.dispose);
    await c1.initialize();
    final localRole = await c1.addRole('心声');
    await c1.saveFeatureRule(left: '（', right: '）', roleId: localRole.id);
    await c1.setOverride(0, localRole.id);

    final list = await c1.listCopyableProfiles();
    expect(list.map((e) => e.$1), contains('book-src'));

    // merge：本书心声保留，新增系统精灵（新 id），规则指向新 id
    await c1.copyCastFromBook('book-src', merge: true);
    expect(c1.settings.roleById(localRole.id), isNotNull);
    final copiedRole = c1.settings.roles
        .firstWhere((r) => r.name == '系统精灵');
    expect(copiedRole.id, isNot('src_role'));
    expect(copiedRole.id, isNot(localRole.id));
    expect(c1.settings.rules.any((r) => r.left == '系统：' && r.roleId == copiedRole.id), isTrue);
    expect(c1.roleVoice(copiedRole.id).presetId, 'system_voice');
    expect(c1.settings.overrides.length, 1, reason: '只保留本书自己的 override');

    // replace：本书自建角色全清，只剩旁白 + 源书角色；override 清空
    await c1.copyCastFromBook('book-src', merge: false);
    expect(c1.settings.roleById(localRole.id), isNull);
    expect(c1.settings.overrides, isEmpty);
    expect(c1.settings.rules.where((r) => r.left == '（'), isEmpty);
    expect(c1.settings.rules, hasLength(2));
  });

  testWidgets('设置：倍速、声线、试听、持久化、引擎不可用恢复、错误与定时', (tester) async {
    final fake = FakeSpeechEngine();
    final c = await _ready(fake);
    addTearDown(c.dispose);
    await c.play();
    fake.startLast();
    await tester.pump();

    await c.setRate(1.5);
    expect(fake.requests.last.rate, closeTo(.92 * 1.5, .001));
    await c.setRate(9.0);
    expect(c.settings.rate, 2.0);

    final before = fake.requests.length;
    await c.setRoleVoice(narratorId, voiceFromPreset('elder'));
    expect(c.roleVoice(narratorId).pitch, closeTo(.76, .001));
    expect(c.roleVoice(narratorId).rate, closeTo(.86, .001));
    expect(fake.requests.length, before + 1);

    await c.setRoleVoice('role_a', voiceFromPreset('gentle_female'));
    expect(c.roleVoice('role_a').presetId, 'gentle_female');
    await c.resetRoleVoice('role_a');
    expect(c.roleVoice('role_a').presetId, 'warm_female',
        reason: '恢复默认走按性别默认档位（女性→温暖女声）');

    await c.previewRole('role_a');
    expect(c.previewing, isTrue);
    expect(fake.requests.last.text, '我是梅茵，请听我的声音。');
    expect(fake.requests.last.utteranceId, startsWith('preview-'));
    fake.completeLast();
    await tester.pump();
    expect(c.previewing, isFalse);
    expect(fake.requests.last.utteranceId, startsWith('listen-'));

    await c.pause();
    await c.setSleepMinutes(15);
    await c.setSleepMinutes(0);
    expect(c.sleepMinutes, 0);
  });

  testWidgets('定时关闭到点自动暂停；引擎不可用 / 错误处理', (tester) async {
    final badSnap = FakeSpeechEngine(
        snapshot: const TtsSnapshot.unsupported('本平台没有系统语音'));
    final c0 = _controller(badSnap, bookId: 'bad');
    addTearDown(c0.dispose);
    await c0.initialize();
    expect(c0.engineProblem, isTrue);
    await c0.play();
    expect(c0.playing, isFalse);
    expect(badSnap.requests, isEmpty);
    badSnap.snapshot = FakeSpeechEngine.readySnapshot;
    await c0.retryEngine();
    expect(c0.engineProblem, isFalse);

    final fake = FakeSpeechEngine();
    final c = await _ready(fake);
    addTearDown(c.dispose);
    await c.play();
    fake.startLast();
    await tester.pump();
    await c.setSleepMinutes(1);
    await tester.pump(const Duration(seconds: 61));
    expect(c.playing, isFalse);
    expect(c.sleepMinutes, 0);

    await c.play();
    fake.startLast();
    await tester.pump();
    fake.failLast('语音引擎没有响应');
    await tester.pump();
    expect(c.playing, isFalse);
    expect(c.playError, '语音引擎没有响应');
    await c.play();
    expect(c.playError, isNull);
    await c.pause();
  });
}
