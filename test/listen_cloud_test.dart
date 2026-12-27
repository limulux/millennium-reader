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

ListenController _controller(
  FakeSpeechEngine engine, {
  String bookId = 'b-cloud',
}) =>
    ListenController(
      bookId: bookId,
      chapterTitles: _titles,
      chapterContents: _contents,
      engine: engine,
    );

Future<void> _seed(String bookId) => const ListenSettingsStore().save(
      bookId,
      const ListenSettings(
        roles: [
          ListenRole(id: narratorId, name: '旁白', order: 0),
          ListenRole(id: 'role_a', name: '梅茵', gender: RoleGender.female, order: 1),
        ],
        voices: {
          'role_a': RoleVoice(
            presetId: 'warm_female',
            pitch: 1.0,
            rate: .98,
            cloudVoiceId: 'edge:zh-CN-XiaoxiaoNeural',
          ),
        },
        rules: [
          FeatureRule(id: 'q', left: '「', right: '」', roleId: 'role_a'),
        ],
      ),
    );

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('默认云端：请求带云端音色与本机兜底、预取后续 4 句窗口；切本机来源立即重读并持久化',
      (tester) async {
    await _seed('b-cloud');
    final fake =
        FakeSpeechEngine(snapshot: FakeSpeechEngine.cloudReadySnapshot);
    final c = _controller(fake);
    addTearDown(c.dispose);
    await c.initialize();

    expect(c.settings.voiceSource, VoiceSource.cloud);
    expect(c.cloudAvailable, isTrue);
    expect(c.effectiveVoiceSource, VoiceSource.cloud);
    expect(c.roleVoice(narratorId).cloudVoiceId, 'edge:zh-CN-YunyangNeural',
        reason: '沉稳旁白预设默认搭配云扬');
    expect(c.pickVoiceId(narratorId, c.roleVoice(narratorId)),
        'edge:zh-CN-YunyangNeural');
    expect(c.pickVoiceId('role_a', c.roleVoice('role_a')),
        'edge:zh-CN-XiaoxiaoNeural');

    await c.play();
    final first = fake.requests.last;
    expect(first.text, c.lines[0].text);
    expect(first.voiceId, 'edge:zh-CN-YunyangNeural');
    expect(first.fallbackVoiceId, 'zh-male', reason: '兜底用本机旁白男声');
    expect(first.pitch, closeTo(.94, .001));
    expect(first.rate, closeTo(.92, .001));

    // 预取窗口覆盖 cursor+1 到 cursor+4 共 4 句
    final pfTexts = fake.prefetched.map((e) => e.text).toSet();
    for (var i = 1; i <= ListenController.prefetchAhead; i++) {
      expect(pfTexts, contains(c.lines[i].text), reason: '第 ${i + 1} 句应已预取');
    }
    expect(fake.prefetched.last.utteranceId, startsWith('prefetch-'));
    expect(fake.prefetched.last.voiceId, startsWith('edge:'));
    expect(fake.prefetched.last.fallbackVoiceId, isNotNull);

    // 给旁白指定云端「云夏」：播放中旁白句立刻重读
    await c.setRoleVoice(narratorId,
        c.roleVoice(narratorId).copyWith(cloudVoiceId: 'edge:zh-CN-YunxiaNeural'));
    expect(c.roleVoice(narratorId).cloudVoiceId, 'edge:zh-CN-YunxiaNeural');
    expect(fake.requests.last.voiceId, 'edge:zh-CN-YunxiaNeural');
    expect(fake.requests.last.fallbackVoiceId, 'zh-male');

    // 切到本机来源：立即用系统声线重读，云端映射保留
    await c.setVoiceSource(VoiceSource.system);
    expect(c.settings.voiceSource, VoiceSource.system);
    expect(c.effectiveVoiceSource, VoiceSource.system);
    expect(fake.requests.last.voiceId, 'zh-male');
    expect(c.roleVoice(narratorId).cloudVoiceId, 'edge:zh-CN-YunxiaNeural');

    // 持久化：新控制器读回「本机来源」与云端映射
    final restored = _controller(fake);
    addTearDown(restored.dispose);
    await restored.initialize();
    expect(restored.settings.voiceSource, VoiceSource.system);
    expect(restored.effectiveVoiceSource, VoiceSource.system);
    expect(restored.roleVoice(narratorId).cloudVoiceId,
        'edge:zh-CN-YunxiaNeural');

    // 切回云端：恢复用云夏
    await restored.play();
    await restored.setVoiceSource(VoiceSource.cloud);
    expect(restored.effectiveVoiceSource, VoiceSource.cloud);
    expect(fake.requests.last.voiceId, 'edge:zh-CN-YunxiaNeural');
    await restored.pause();
  });

  testWidgets('云端降级事件：fallback start 亮提示，随后云端成功 start 清掉；切来源也清掉',
      (tester) async {
    final fake =
        FakeSpeechEngine(snapshot: FakeSpeechEngine.cloudReadySnapshot);
    final c = _controller(fake);
    addTearDown(c.dispose);
    await c.initialize();
    await c.play();
    expect(fake.requests.last.voiceId, startsWith('edge:'));
    expect(c.fallbackActive, isFalse);

    fake.startLast(fallback: true);
    await tester.pump();
    expect(c.speaking, isTrue);
    expect(c.usingFallback, isTrue);
    expect(c.fallbackActive, isTrue);

    fake.completeLast(fallback: true);
    await tester.pump();
    await tester.pump(
        const Duration(milliseconds: ListenController.crossSpeakerGapMs + 10));
    await tester.pump();
    expect(fake.requests, hasLength(2));
    expect(fake.requests.last.voiceId, startsWith('edge:'));
    fake.startLast();
    await tester.pump();
    expect(c.usingFallback, isFalse);
    expect(c.fallbackActive, isFalse);

    fake.completeLast();
    await tester.pump();
    await tester.pump(
        const Duration(milliseconds: ListenController.crossSpeakerGapMs + 10));
    await tester.pump();
    expect(fake.requests, hasLength(3));
    fake.startLast(fallback: true);
    await tester.pump();
    expect(c.fallbackActive, isTrue);
    await c.setVoiceSource(VoiceSource.system);
    expect(c.usingFallback, isFalse);
    expect(c.fallbackActive, isFalse);
    await c.pause();
  });

  testWidgets('没有云端音色的引擎（Web / 基线）：默认云端设置自动落回本机语音',
      (tester) async {
    final fake = FakeSpeechEngine();
    final c = _controller(fake);
    addTearDown(c.dispose);
    await c.initialize();

    expect(c.settings.voiceSource, VoiceSource.cloud, reason: '设置默认仍是云端');
    expect(c.cloudAvailable, isFalse);
    expect(c.effectiveVoiceSource, VoiceSource.system);
    expect(c.fallbackActive, isFalse);

    await c.play();
    expect(fake.requests.last.voiceId, 'zh-male');
    expect(fake.requests.last.fallbackVoiceId, 'zh-male');
    await c.pause();
  });

  test('设置 JSON：缺省 source 视为云端；旁白强制第一；清理指向已删角色的 override 和规则', () {
    const legacy = ListenSettings(castEnabled: false, rate: 1.5);
    expect(legacy.voiceSource, VoiceSource.cloud);
    expect(ListenSettings.fromJson(legacy.toJson()).voiceSource,
        VoiceSource.cloud);

    const rv = RoleVoice(
      presetId: 'bright_female',
      voiceId: 'zh-female',
      cloudVoiceId: 'edge:zh-CN-YunxiaNeural',
      pitch: 1.1,
      rate: 1.0,
    );
    expect(RoleVoice.fromJson(rv.toJson()), rv);

    final old = RoleVoice.fromJson({
      'preset': 'steady',
      'voice': 'zh-male',
      'pitch': .94,
      'rate': .92,
    });
    expect(old!.cloudVoiceId, isEmpty);

    // 1.0.13 旧自动角色残留：旁白不在 roles 数组里、override 指向不存在的 'r:梅茵'
    final cleaned = ListenSettings.fromJson({
      'cast': true,
      'rate': 1.0,
      'voices': {},
      'roles': [
        {'id': 'u_1', 'name': '系统', 'order': 5}
      ],
      'overrides': {'0:12': 'r:梅茵', '0:30': 'u_1'},
      'rules': [
        {'id': 'ok', 'left': '系统：', 'right': '', 'role': 'u_1'},
        {'id': 'bad', 'left': '「', 'right': '」', 'role': 'r:梅茵'},
      ],
    });
    expect(cleaned.roles.first.id, narratorId);
    expect(cleaned.roles[1].id, 'u_1');
    expect(cleaned.roles[1].order, 1);
    expect(cleaned.overrides, {'0:30': 'u_1'});
    expect(cleaned.rules, hasLength(1));
    expect(cleaned.rules.single.id, 'ok');
  });
}
