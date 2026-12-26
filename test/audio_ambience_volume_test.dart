import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/ambience.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 只记录 start / restart 时刻的 total，不真的创建或播放 AudioPlayer。
class _RecordingAmbience extends AmbienceMixer {
  _RecordingAmbience() : super(random: Random(1));

  final List<double> totalsAtStart = <double>[];
  final List<double> totalsAtRestart = <double>[];
  int starts = 0;
  int restarts = 0;

  @override
  Future<void> start() async {
    starts++;
    totalsAtStart.add(total);
  }

  @override
  Future<void> restart() async {
    restarts++;
    totalsAtRestart.add(total);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('环境音音量独立于音效音量：setVolume 只动翻页/书架池，setAmbienceVolume 只动环境音 total',
      () {
    final audio = AudioService(random: Random(1));
    addTearDown(audio.dispose);
    final fullAmbience = audio.ambience.defaultTotal;

    // 构造默认：环境音独立音量 0.8 → total = defaultTotal(0.15) × 0.8。
    expect(audio.ambienceGain, 0.8);
    expect(audio.ambience.total, closeTo(fullAmbience * 0.8, 1e-9));
    expect(audio.bank.gain, 0.75, reason: 'PageSoundBank 初始 gain（等待 setVolume 同步）');
    expect(audio.shelf.gain, 0.75);

    audio.setVolume(0.4);
    expect(audio.bank.gain, 0.4);
    expect(audio.shelf.gain, 0.4);
    expect(audio.ambienceGain, 0.8, reason: '调音效音量不应改变环境音音量');
    expect(audio.ambience.total, closeTo(fullAmbience * 0.8, 1e-9));

    audio.setAmbienceVolume(0.35);
    expect(audio.ambienceGain, 0.35);
    expect(audio.ambience.total, closeTo(fullAmbience * 0.35, 1e-9));
    expect(audio.bank.gain, 0.4, reason: '调环境音音量不应改变音效增益');
    expect(audio.shelf.gain, 0.4);

    audio.setVolume(1.0);
    expect(audio.ambience.total, closeTo(fullAmbience * 0.35, 1e-9));

    // 越界钳制，不影响另一路。
    audio.setAmbienceVolume(2.5);
    expect(audio.ambienceGain, 1.0);
    expect(audio.ambience.total, closeTo(fullAmbience, 1e-9));
    expect(audio.bank.gain, 1.0);
    expect(audio.shelf.gain, 1.0);
    audio.setAmbienceVolume(-0.3);
    expect(audio.ambienceGain, 0.0);
    expect(audio.ambience.total, 0.0);
    expect(audio.bank.gain, 1.0);
    expect(audio.shelf.gain, 1.0);
  });

  test('构造时可指定环境音音量：默认 0.8，传入 0.5 时 total = defaultTotal × 0.5', () {
    final audio = AudioService(random: Random(2), ambienceVolume: 0.5);
    addTearDown(audio.dispose);
    expect(audio.ambienceGain, 0.5);
    expect(audio.ambience.total,
        closeTo(audio.ambience.defaultTotal * 0.5, 1e-9));
    expect(audio.bank.gain, 0.75);
    expect(audio.shelf.gain, 0.75);
  });

  test('enterReader / refreshAmbience 按当前 ambienceVolume 应用 total，不被重置；关环境音时不启动',
      () async {
    SharedPreferences.setMockInitialValues({});
    final ambience = _RecordingAmbience();
    final audio = AudioService(random: Random(3), ambience: ambience);
    addTearDown(audio.dispose);
    final full = ambience.defaultTotal;

    audio.setAmbienceVolume(0.35);
    await audio.enterReader(const DebugFlags());
    expect(ambience.starts, 1);
    expect(ambience.totalsAtStart.single, closeTo(full * 0.35, 1e-9),
        reason: '淡入必须用独立环境音音量，而不是翻页音量/默认值');

    await audio.enterReader(const DebugFlags(ambience: false));
    expect(ambience.starts, 1, reason: '环境音关闭时不 start');

    audio.setAmbienceVolume(0.65);
    await audio.refreshAmbience(const DebugFlags());
    expect(ambience.restarts, 1);
    expect(ambience.totalsAtRestart.single, closeTo(full * 0.65, 1e-9));

    await audio.refreshAmbience(const DebugFlags(ambience: false));
    expect(ambience.restarts, 1);

    // 就算 mixer 的 total 被别处改掉，再次 enterReader 仍按当前独立音量重新应用。
    ambience.setTotal(0.0);
    await audio.enterReader(const DebugFlags());
    expect(ambience.starts, 2);
    expect(ambience.total, closeTo(full * 0.65, 1e-9));

    // 调音效音量后再进：环境音 total 不受影响。
    audio.setVolume(0.1);
    await audio.refreshAmbience(const DebugFlags());
    expect(ambience.total, closeTo(full * 0.65, 1e-9));
  });
}
