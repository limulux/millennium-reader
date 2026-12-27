import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/listen/listen_settings.dart';
import 'package:paper_book_reader/listen/script.dart';
import 'package:paper_book_reader/listen/script_builder.dart';

void main() {
  ListenSettings settingsWith(List<FeatureRule> rules) => ListenSettings(
        roles: const [
          ListenRole(id: narratorId, name: '旁白', order: 0),
          ListenRole(id: 'a', name: '心声', order: 1),
          ListenRole(id: 'b', name: '系统', order: 2),
        ],
        rules: rules,
      );

  test('成对括号规则：本句自带括号归对应角色，剥掉括号送朗读但显示保留括号', () {
    final book = buildFeatureScript(
      ['他推开门。\n（今天一定要冷静。）\n【叮，任务来了。】\n普通旁白。'],
      settingsWith(const [
        FeatureRule(id: 'r1', left: '（', right: '）', roleId: 'a'),
      ]),
    );
    final segs = book.chapters.single.segments;
    expect(segs.map((s) => s.text), [
      '他推开门。',
      '今天一定要冷静。',
      '【叮，任务来了。】'.replaceAll('【', '').replaceAll('】', ''),
      '普通旁白。',
    ]);
    expect(segs[0].speakerId, narratorId);
    expect(segs[1].speakerId, 'a');
    expect(segs[1].enclosingLeft, '（');
    expect(segs[1].enclosingRight, '）');
    expect(segs[1].displayText, '（今天一定要冷静。）');
    expect(segs[1].matchedRuleId, 'r1');
    expect(segs[2].speakerId, narratorId, reason: '未建【】规则时未命中的句子归旁白');
    expect(segs[3].speakerId, narratorId);
    expect(book.roles, hasLength(2), reason: 'ScriptBook.roles 只放自建非旁白角色');
  });

  test('跨句括号栈：一对括号包多句时后续句都继承外层括号；换行与闭合后归旁白', () {
    const text = '（第一句心想。第二句还是心想！第三句也是。）\n'
        '（本行没闭合\n'
        '下一行不会受影响。';
    final book = buildFeatureScript(
      [text],
      settingsWith(const [
        FeatureRule(id: 'r1', left: '（', right: '）', roleId: 'a'),
      ]),
    );
    final segs = book.chapters.single.segments;
    expect(segs, hasLength(5));
    for (var i = 0; i < 3; i++) {
      expect(segs[i].speakerId, 'a', reason: '第 $i 句都在同一对括号里');
      expect(segs[i].enclosingLeft, '（');
    }
    expect(segs[0].text, '第一句心想。');
    expect(segs[1].text, '第二句还是心想！');
    expect(segs[2].text, '第三句也是。');
    expect(segs[3].speakerId, 'a');
    expect(segs[4].speakerId, narratorId, reason: '换行清空括号栈，漏闭合不污染后面');
  });

  test('开头字样规则（right 为空）：匹配开头并剥掉前缀朗读', () {
    final book = buildFeatureScript(
      ['系统：恭喜您升级成功。\n（系统：括号里的系统提示）\n普通一句话。'],
      settingsWith(const [
        FeatureRule(id: 'sys', left: '系统：', roleId: 'b'),
      ]),
    );
    final segs = book.chapters.single.segments;
    expect(segs[0].speakerId, 'b');
    expect(segs[0].text, '恭喜您升级成功。');
    expect(segs[1].speakerId, 'b', reason: '剥外层括号后开头是系统：也命中前缀规则');
    expect(segs[2].speakerId, narratorId);
  });

  test('规则优先级：同分排在前面的规则先生效；开关与顺序可调', () {
    const text = '（同一句话。）';
    final rules = [
      const FeatureRule(id: 'first', left: '（', right: '）', roleId: 'a'),
      const FeatureRule(id: 'second', left: '（', right: '）', roleId: 'b'),
    ];
    final book = buildFeatureScript([text], settingsWith(rules));
    expect(book.chapters.single.segments.single.speakerId, 'a');

    final swapped = buildFeatureScript(
        [text], settingsWith([rules[1], rules[0]]));
    expect(swapped.chapters.single.segments.single.speakerId, 'b');

    final disabled = buildFeatureScript(
        [text],
        settingsWith([
          const FeatureRule(
              id: 'first', left: '（', right: '）', roleId: 'a', enabled: false),
          rules[1],
        ]));
    expect(disabled.chapters.single.segments.single.speakerId, 'b');
  });

  test('分句坐标与 key 只跟原文走，改规则不漂移', () {
    const chapter = '第一句旁白。\n「第二句对话，很长。」\n第三句旁白。';
    final a = buildFeatureScript([chapter], const ListenSettings());
    final b = buildFeatureScript(
        [chapter],
        settingsWith(const [
          FeatureRule(id: 'r', left: '「', right: '」', roleId: 'a'),
        ]));
    final keysA = a.chapters.single.segments.map((s) => s.key).toList();
    final keysB = b.chapters.single.segments.map((s) => s.key).toList();
    expect(keysA, keysB);
    expect(keysA.toSet(), hasLength(keysA.length));
  });

  test('countFeatureMatches / suggestFeatureForSegment / extractFeatureFromSelection', () {
    const chapters = ['（心声一。）\n系统：任务开始。\n普通旁白。\n「对话。」'];
    expect(countFeatureMatches(chapters, '（', '）'), 1);
    expect(countFeatureMatches(chapters, '系统：', ''), 1);
    expect(countFeatureMatches(chapters, '  ', ''), 0);
    expect(countFeatureMatches(chapters, '「', '」'), 1);

    final book = buildFeatureScript(chapters, const ListenSettings());
    final segs = book.chapters.single.segments;
    final sug0 = suggestFeatureForSegment(segs[0], const []);
    expect(sug0.left, '（');
    expect(sug0.right, '）');
    final sug1 = suggestFeatureForSegment(segs[1], const []);
    expect(sug1.left, '系统：');
    expect(sug1.right, '');

    expect(extractFeatureFromSelection('（这是一段心声）').left, '（');
    expect(extractFeatureFromSelection('（这是一段心声）').right, '）');
    expect(extractFeatureFromSelection('【系统】提示：你好').left, '【');
    expect(extractFeatureFromSelection('系统：您有新的消息').left, '系统：');
    expect(extractFeatureFromSelection('系统：您有新的消息').right, '');
    expect(extractFeatureFromSelection('完全没有符号的一句话').left, isEmpty);
  });
}
