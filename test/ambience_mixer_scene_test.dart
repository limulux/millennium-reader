import 'dart:math';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/ambience.dart';
import 'package:paper_book_reader/audio/ambience_scene.dart';

/// 记录调用的假播放器（不碰平台通道）。
class _FakePlayer implements AudioPlayer {
  final List<String> sources = <String>[];
  final List<double> volumes = <double>[];
  final List<ReleaseMode> releaseModes = <ReleaseMode>[];
  final List<double> playbackRates = <double>[];
  int resumes = 0;
  int stops = 0;
  int pauses = 0;
  int disposes = 0;

  @override
  Future<void> setReleaseMode(ReleaseMode releaseMode) async {
    releaseModes.add(releaseMode);
  }

  @override
  Future<void> setSource(Source source) async {
    sources.add(source.toString());
  }

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
  }

  @override
  Future<void> setPlaybackRate(double playbackRate) async {
    playbackRates.add(playbackRate);
  }

  @override
  Future<void> resume() async {
    resumes++;
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> pause() async {
    pauses++;
  }

  @override
  Future<void> dispose() async {
    disposes++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('测试假播放器未实现 ${invocation.memberName}');
}

AmbienceMixer _mixer(List<_FakePlayer> players) => AmbienceMixer(
    random: Random(1),
    createPlayer: () {
      final p = _FakePlayer();
      players.add(p);
      return p;
    });

/// 等过 2s 淡入延迟 + 2.5s 淡入。
Future<void> _settleFadeIn(WidgetTester tester) async {
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump(const Duration(seconds: 2));
  await tester.pump(const Duration(milliseconds: 2500));
  await tester.pump();
}

void main() {
  testWidgets('场景长音频：只建一个播放器、循环整段 MP3、0 音量起播后按 total 淡入', (tester) async {
    final players = <_FakePlayer>[];
    final mixer = _mixer(players);
    mixer.setScene(AmbienceScene.rain);
    mixer.setTotal(0.12); // = defaultTotal 0.15 × 环境音音量 0.8

    await mixer.start();
    await tester.pump();
    expect(players.length, 1,
        reason: '场景模式只建 1 个长音频播放器，不建 classic 的 room/wind/bird');
    final p = players.single;
    expect(p.sources.single, contains('audio/ambience/scene_rain.mp3'));
    expect(p.releaseModes.single, ReleaseMode.loop);
    expect(p.volumes.first, 0, reason: '先 0 音量起播，避免爆音');
    expect(p.resumes, 1);
    expect(mixer.isRunning, isTrue);
    expect(mixer.usesBuiltInScene, isTrue);

    // 2 秒淡入延迟内仍为 0；之后 2.5s 淡入到 total × 4（成品与自定义同一档补偿）。
    expect(p.volumes.last, 0);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump(const Duration(milliseconds: 1250));
    expect(p.volumes.last, closeTo(0.12 * 4.0 * 0.5, 0.06), reason: '淡入中途约为一半');
    await tester.pump(const Duration(milliseconds: 1250));
    await tester.pump();
    expect(p.volumes.last, closeTo(0.12 * 4.0, 1e-6),
        reason: '淡入完成后 = total × 4');

    // 环境音音量变化：直接改场景播放器增益。
    mixer.setTotal(0.06);
    await tester.pump();
    expect(p.volumes.last, closeTo(0.06 * 4.0, 1e-6));

    // stop：1s 淡出后停掉场景播放器。
    await mixer.stop();
    await tester.pump(const Duration(milliseconds: 500));
    expect(p.stops, 0, reason: '淡出期间还没停');
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump();
    expect(p.stops, 1, reason: '淡出结束后 stop 场景播放器');
    expect(mixer.isRunning, isFalse);

    await mixer.dispose();
    await tester.pump();
    expect(p.disposes, 1);
  });

  testWidgets('restart 换场景：先停旧场景再以 0 音量起新场景；suspend/resume 只恢复当前源',
      (tester) async {
    final players = <_FakePlayer>[];
    final mixer = _mixer(players);
    mixer.setTotal(0.12);
    mixer.setScene(AmbienceScene.rain);
    await mixer.start();
    await _settleFadeIn(tester);
    final p = players.single;
    expect(p.volumes.last, closeTo(0.48, 1e-6));

    // 换「炉火夜读」：restart 会 stop 旧源 → 重新 setSource → 0 音量 → 淡入。
    mixer.setScene(AmbienceScene.hearth);
    await mixer.restart();
    await tester.pump();
    expect(players.length, 1, reason: '同一场景播放器复用，不重复创建');
    expect(p.stops, 1, reason: '旧场景先停掉');
    expect(p.sources.last, contains('audio/ambience/scene_hearth.mp3'));
    expect(p.releaseModes.last, ReleaseMode.loop);
    expect(p.volumes.last, 0, reason: 'restart 重新从 0 淡入');
    expect(p.resumes, 2);
    await _settleFadeIn(tester);
    expect(p.volumes.last, closeTo(0.48, 1e-6));

    // 切后台：pause；回前台：恢复当前场景。
    await mixer.suspend();
    expect(p.pauses, 1);
    final resumesBefore = p.resumes;
    await mixer.resume();
    expect(p.resumes, resumesBefore + 1);
    expect(p.sources.last, contains('scene_hearth.mp3'));

    // 退出：淡出 1s 后 stop。
    await mixer.stop();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(p.stops, 2);

    await mixer.dispose();
    await tester.pump();
    expect(p.disposes, 1);
  });

  testWidgets('classic 三层混音保留；切场景再切自定义：自定义优先，清掉后回到所选场景', (tester) async {
    final players = <_FakePlayer>[];
    final mixer = _mixer(players);
    mixer.setTotal(0.12);

    // ——— classic：room + wind 两个循环 + 一个鸟鸣播放器 ———
    await mixer.start();
    await tester.pump();
    expect(players.length, 3, reason: 'classic 仍创建 room / wind / bird 三个播放器');
    final room = players[0];
    final wind = players[1];
    final bird = players[2];
    expect(room.sources.single, contains('audio/ambience/room_loop.wav'));
    expect(wind.sources.single, contains('audio/ambience/wind_loop.wav'));
    expect(room.releaseModes.last, ReleaseMode.loop);
    expect(wind.releaseModes.last, ReleaseMode.loop);
    expect(bird.releaseModes.single, ReleaseMode.stop);
    expect(mixer.usesBuiltInScene, isFalse);

    await _settleFadeIn(tester);
    expect(room.volumes.last, closeTo(0.12 * 0.55, 1e-6),
        reason: 'classic 各层仍按权重分 total');
    expect(wind.volumes.last, closeTo(0.12 * 0.15, 1e-6));

    // 鸟鸣：等 9–26s 的随机间隔，至少响一次，音高/音量有随机变化。
    await tester.pump(const Duration(seconds: 27));
    expect(bird.resumes, greaterThanOrEqualTo(1));
    expect(bird.sources.first, contains('audio/ambience/bird_'));
    expect(bird.playbackRates, isNotEmpty);
    expect(bird.volumes.last,
        inInclusiveRange(0.12 * 0.30 * 0.7 - 1e-9, 0.12 * 0.30 + 1e-9),
        reason: '鸟鸣层按 birds 权重 × 随机 0.7–1.0 音量起播');

    // ——— 切到场景：停掉三层，起一条长音频 ———
    mixer.setScene(AmbienceScene.rain);
    await mixer.restart();
    await tester.pump();
    expect(players.length, 4, reason: '场景播放器按需单独创建');
    final scenePlayer = players[3];
    expect(scenePlayer.sources.single, contains('scene_rain.mp3'));
    expect(scenePlayer.releaseModes.single, ReleaseMode.loop);
    expect(room.stops, greaterThanOrEqualTo(1));
    expect(wind.stops, greaterThanOrEqualTo(1));
    expect(bird.stops, greaterThanOrEqualTo(1));
    expect(mixer.usesBuiltInScene, isTrue);
    await _settleFadeIn(tester);
    expect(scenePlayer.volumes.last, closeTo(0.48, 1e-6));

    // ——— 设置自定义音频：优先于内置场景 ———
    mixer.setCustomSource(AssetSource('audio/ambience/bird_1.wav'));
    expect(mixer.usesCustom, isTrue);
    expect(mixer.usesBuiltInScene, isFalse);
    await mixer.restart();
    await tester.pump();
    final custom = players[4];
    expect(custom.sources.single, contains('bird_1.wav'));
    expect(custom.releaseModes.single, ReleaseMode.loop);
    expect(scenePlayer.stops, 1, reason: '切到自定义源时停掉场景播放器');
    await _settleFadeIn(tester);
    expect(custom.volumes.last, closeTo(0.48, 1e-6),
        reason: '自定义音频沿用同一档 4× 补偿');

    // suspend/resume：自定义激活时只恢复自定义播放器，不唤醒旧场景。
    await mixer.suspend();
    final sceneResumes = scenePlayer.resumes;
    final loopResumes = room.resumes;
    final customResumes = custom.resumes;
    await mixer.resume();
    expect(custom.resumes, customResumes + 1);
    expect(scenePlayer.resumes, sceneResumes,
        reason: 'resume 不应把之前 stop 的场景/三层又拉起来');
    expect(room.resumes, loopResumes);

    // ——— 清掉自定义源 → 回到仍被选中的 rain 场景 ———
    mixer.setCustomSource(null);
    await mixer.restart();
    await tester.pump();
    expect(mixer.usesBuiltInScene, isTrue);
    expect(scenePlayer.sources.last, contains('scene_rain.mp3'));
    expect(scenePlayer.resumes, sceneResumes + 1);
    expect(custom.stops, greaterThanOrEqualTo(1));
    await _settleFadeIn(tester);
    expect(scenePlayer.volumes.last, closeTo(0.48, 1e-6));

    await mixer.stop();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await mixer.dispose();
    await tester.pump();
    expect(scenePlayer.disposes, 1);
    expect(room.disposes, 1);
    expect(custom.disposes, 1);
  });
}
