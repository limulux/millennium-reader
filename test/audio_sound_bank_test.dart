import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/audio/shelf_sound_bank.dart';
import 'package:paper_book_reader/audio/sound_bank.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';

/// 只记录调用、不碰平台通道的假播放器。
///
/// PageSoundBank / ShelfSoundBank 都接受 `createPlayer` 注入，测试里就能
/// 精确检查「预载了哪几条采样、用多大音量起播、有没有真的 resume」。
class _FakeAudioPlayer implements AudioPlayer {
  final List<String> sources = <String>[];
  final List<double> volumes = <double>[];
  int resumes = 0;
  int stops = 0;
  int disposes = 0;

  @override
  Future<void> setReleaseMode(ReleaseMode releaseMode) async {}

  @override
  Future<void> setPlayerMode(PlayerMode mode) async {}

  @override
  Future<void> setAudioContext(AudioContext ctx) async {}

  @override
  Future<void> setSource(Source source) async {
    sources.add(source.toString());
  }

  @override
  Future<void> setVolume(double volume) async {
    volumes.add(volume);
  }

  @override
  Future<void> stop() async {
    stops++;
  }

  @override
  Future<void> resume() async {
    resumes++;
  }

  @override
  Future<void> dispose() async {
    disposes++;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('测试假播放器未实现 ${invocation.memberName}');
}

double _volumeOf(_FakeAudioPlayer player) => player.volumes.last;

bool _sameBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// 读取 16bit PCM WAV 的格式与响度统计。
class _WavStats {
  _WavStats({
    required this.channels,
    required this.sampleRate,
    required this.bitsPerSample,
    required this.peak,
    required this.rms,
    required this.duration,
  });

  final int channels;
  final int sampleRate;
  final int bitsPerSample;
  final double peak;
  final double rms;
  final double duration;
}

_WavStats _readWav(String path) {
  final bytes = File(path).readAsBytesSync();
  expect(String.fromCharCodes(bytes.sublist(0, 4)), 'RIFF', reason: path);
  expect(String.fromCharCodes(bytes.sublist(8, 12)), 'WAVE', reason: path);
  final data = ByteData.sublistView(bytes);
  int? channels, sampleRate, bits;
  int? dataOffset, dataLength;
  var offset = 12;
  while (offset + 8 <= bytes.length) {
    final id = String.fromCharCodes(bytes.sublist(offset, offset + 4));
    final size = data.getUint32(offset + 4, Endian.little);
    if (id == 'fmt ') {
      channels = data.getUint16(offset + 10, Endian.little);
      sampleRate = data.getUint32(offset + 12, Endian.little);
      bits = data.getUint16(offset + 22, Endian.little);
    } else if (id == 'data') {
      dataOffset = offset + 8;
      dataLength = size;
      break;
    }
    offset += 8 + size + (size.isOdd ? 1 : 0);
  }
  expect(dataOffset, isNotNull, reason: '$path 缺少 data 块');
  expect(channels, 1, reason: '$path 应为单声道');
  expect(sampleRate, 44100, reason: '$path 应为 44.1kHz');
  expect(bits, 16, reason: '$path 应为 16bit');
  final samples = dataLength! ~/ 2;
  var peak = 0.0;
  var sumSquares = 0.0;
  for (var i = 0; i < samples; i++) {
    final v = data.getInt16(dataOffset! + i * 2, Endian.little) / 32768.0;
    final a = v.abs();
    if (a > peak) peak = a;
    sumSquares += v * v;
  }
  return _WavStats(
    channels: channels!,
    sampleRate: sampleRate!,
    bitsPerSample: bits!,
    peak: peak,
    rms: sqrt(sumSquares / samples),
    duration: samples / sampleRate,
  );
}

void main() {
  group('音频资产', () {
    test('翻页样本已完成响度规范化：峰值 >= 0.7、RMS >= 0.025（原来只有 0.04–0.25 / 0.004–0.024）',
        () {
      for (var i = 1; i <= 6; i++) {
        final stats = _readWav('assets/audio/page/record_turn_$i.wav');
        expect(stats.peak, greaterThanOrEqualTo(0.7),
            reason: 'record_turn_$i 的峰值应接近满刻度');
        expect(stats.rms, greaterThanOrEqualTo(0.025),
            reason: 'record_turn_$i 的整体响度应明显高于旧样本');
      }
    });

    test('取书 / 翻开 / 归架新样本存在、格式为 16bit 44.1k 单声道，响度够听清', () {
      for (final name in ['shelf_pull_1', 'shelf_pull_2']) {
        final stats = _readWav('assets/audio/ui/$name.wav');
        expect(stats.duration, inInclusiveRange(0.3, 0.75), reason: name);
        expect(stats.peak, greaterThanOrEqualTo(0.25), reason: name);
        expect(stats.rms, greaterThanOrEqualTo(0.04), reason: name);
      }
      for (final name in ['shelf_open_1', 'shelf_open_2']) {
        final stats = _readWav('assets/audio/ui/$name.wav');
        expect(stats.duration, inInclusiveRange(0.5, 1.1), reason: name);
        expect(stats.peak, greaterThanOrEqualTo(0.2), reason: name);
        expect(stats.rms, greaterThanOrEqualTo(0.04), reason: name);
      }
      for (final name in ['shelf_shelve_1', 'shelf_shelve_2']) {
        final stats = _readWav('assets/audio/ui/$name.wav');
        expect(stats.duration, inInclusiveRange(0.2, 0.5), reason: name);
        expect(stats.peak, greaterThanOrEqualTo(0.4), reason: name);
        expect(stats.rms, greaterThanOrEqualTo(0.04), reason: name);
      }
      // 两条取书 / 两条归架不是同一个文件的复制，轮换才有意义。
      expect(
        File('assets/audio/ui/shelf_pull_1.wav').readAsBytesSync(),
        isNot(equals(
            File('assets/audio/ui/shelf_pull_2.wav').readAsBytesSync())),
      );
      expect(
        File('assets/audio/ui/shelf_shelve_1.wav').readAsBytesSync(),
        isNot(equals(
            File('assets/audio/ui/shelf_shelve_2.wav').readAsBytesSync())),
      );
      // 取书 / 翻开封面不再复用纸页素材（0.2.4「开书偶尔听到翻页音」的根因）。
      final paperSamples = <List<int>>[
        for (var i = 1; i <= 6; i++)
          File('assets/audio/page/record_turn_$i.wav').readAsBytesSync(),
        for (var i = 1; i <= 3; i++)
          File('assets/audio/page/record_lift_$i.wav').readAsBytesSync(),
      ];
      for (final name in [
        'shelf_pull_1', 'shelf_pull_2', 'shelf_open_1', 'shelf_open_2'
      ]) {
        final bytes = File('assets/audio/ui/$name.wav').readAsBytesSync();
        expect(paperSamples.any((p) => _sameBytes(p, bytes)), isFalse,
            reason: '$name 不应与翻页 / 抬纸素材相同');
      }
    });

    test('书架音效资产已声明的 pubspec 目录包含（assets/audio/ui/）', () {
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('- assets/audio/ui/'));
      for (final name in [
        'shelf_pull_1', 'shelf_pull_2', 'shelf_open_1', 'shelf_open_2',
        'shelf_shelve_1', 'shelf_shelve_2'
      ]) {
        expect(File('assets/audio/ui/$name.wav').existsSync(), isTrue);
      }
    });
  });

  group('PageSoundBank', () {
    test('默认基准音量 1.0，起手 / 渐入都比旧参数响', () async {
      final fakes = <_FakeAudioPlayer>[];
      final bank = PageSoundBank(
        random: Random(7),
        preloadGap: Duration.zero,
        createPlayer: () async {
          final p = _FakeAudioPlayer();
          fakes.add(p);
          return p;
        },
      );
      expect(bank.baseVolume, 1.0);
      await bank.preload();
      expect(fakes.length, 9, reason: '6 个翻页 + 3 个 misc 播放器');
      expect(bank.isPreloaded, isTrue);
      expect(fakes.take(6).map((f) => f.sources.single), [
        for (var i = 1; i <= 6; i++)
          'AssetSource(path: audio/page/record_turn_$i.wav, mimeType: null)',
      ]);

      // 1) 旧用户已保存 volume=0.75：新的起手音量 > 0.6。
      //    旧参数最大也只有 0.85 × 0.85 × 0.75 × 1.1 ≈ 0.526，所以一定更响。
      bank.setGain(0.75);
      await bank.beginTurn(speedFactor: 0);
      final firstPlayer = fakes.take(6).firstWhere((f) => f.resumes == 1);
      final oldUserStart = _volumeOf(firstPlayer);
      expect(oldUserStart, greaterThan(0.6));
      expect(oldUserStart, lessThanOrEqualTo(0.92 * 1.1 * 0.75));
      await bank.endTurn(committed: false, speedFactor: 0);

      // 2) 新用户 volume=1.0：起手 ≈ 0.92、渐入到 ≈ 1.0，旧参数上限只有
      //    0.85 × 0.85 × 1.1 ≈ 0.795，所以整段都更响。
      bank.setGain(1.0);
      await bank.beginTurn(speedFactor: 0);
      final secondPlayer = fakes
          .take(6)
          .firstWhere((f) => f.resumes == 2 || (f.resumes == 1 && f != firstPlayer));
      final newStart = _volumeOf(secondPlayer);
      expect(newStart, greaterThan(0.8));
      final volumesBeforeUpdate = secondPlayer.volumes.length;
      bank.updateTurn(1.0);
      expect(secondPlayer.volumes.length, greaterThan(volumesBeforeUpdate),
          reason: 'updateTurn 应把音量推上去');
      expect(_volumeOf(secondPlayer), greaterThan(0.89));
      expect(_volumeOf(secondPlayer), lessThanOrEqualTo(1.0));
      await bank.endTurn(committed: false, speedFactor: 0);
    });
  });

  group('ShelfSoundBank', () {
    test('预热只建 6 个播放器（2 取书 + 2 翻开 + 2 归架），未预热不播', () async {
      final fakes = <_FakeAudioPlayer>[];
      final bank = ShelfSoundBank(
        random: Random(3),
        preloadGap: Duration.zero,
        createPlayer: () async {
          final p = _FakeAudioPlayer();
          fakes.add(p);
          return p;
        },
      );
      expect(bank.isPreloaded, isFalse);
      await bank.play(ShelfSoundEvent.pull);
      expect(fakes, isEmpty, reason: '预载完成前点书不应临时创建播放器');
      expect(bank.isPreloaded, isFalse);

      // 并发调用 preload 也只建一套。
      final a = bank.preload();
      final b = bank.preload();
      await Future.wait([a, b]);
      expect(bank.isPreloaded, isTrue);
      expect(fakes.length, 6);
      expect(fakes.map((f) => f.sources.single), [
        'AssetSource(path: audio/ui/shelf_pull_1.wav, mimeType: null)',
        'AssetSource(path: audio/ui/shelf_pull_2.wav, mimeType: null)',
        'AssetSource(path: audio/ui/shelf_open_1.wav, mimeType: null)',
        'AssetSource(path: audio/ui/shelf_open_2.wav, mimeType: null)',
        'AssetSource(path: audio/ui/shelf_shelve_1.wav, mimeType: null)',
        'AssetSource(path: audio/ui/shelf_shelve_2.wav, mimeType: null)',
      ]);
      // 预载只是挂好源，不应提前出声。
      expect(fakes.every((f) => f.resumes == 0), isTrue);

      // 已预热后再 preload 不会重复建。
      await bank.preload();
      expect(fakes.length, 6);
    });

    test('取书 / 归架各自轮换、不连续命中同一条；音量跟随 setGain', () async {
      final fakes = <_FakeAudioPlayer>[];
      final bank = ShelfSoundBank(
        random: Random(11),
        preloadGap: Duration.zero,
        createPlayer: () async {
          final p = _FakeAudioPlayer();
          fakes.add(p);
          return p;
        },
      );
      await bank.preload();
      bank.setGain(1.0);

      Future<int> playAndFind(ShelfSoundEvent event) async {
        final before = [for (final f in fakes) f.resumes];
        await bank.play(event);
        final changed = <int>[
          for (var i = 0; i < fakes.length; i++)
            if (fakes[i].resumes > before[i]) i,
        ];
        expect(changed.length, 1, reason: '每次触发只应有一个播放器 resume');
        return changed.single;
      }

      // 取书 4 次：只在 0/1 之间交替，且每次都先 stop 回到开头。
      final pullOrder = <int>[
        for (var i = 0; i < 4; i++) await playAndFind(ShelfSoundEvent.pull),
      ];
      expect(pullOrder.every((i) => i == 0 || i == 1), isTrue);
      expect(pullOrder[0], isNot(pullOrder[1]));
      expect(pullOrder[2], pullOrder[0]);
      expect(pullOrder[3], pullOrder[1]);
      for (final i in {0, 1}) {
        final fake = fakes[i];
        expect(fake.stops, 2, reason: '同一播放器第二次触发也要 stop 后重头播');
        expect(_volumeOf(fake), inInclusiveRange(0.94, 1.0),
            reason: '取书音量 = pullVolume 1.0 × gain 1.0 × ±6% 抖动');
      }
      expect(fakes[2].resumes + fakes[3].resumes, 0);

      // 翻开封面：只在 2/3 之间选。
      final openIndex = await playAndFind(ShelfSoundEvent.open);
      expect(openIndex == 2 || openIndex == 3, isTrue);
      expect(_volumeOf(fakes[openIndex]), inInclusiveRange(0.94, 1.0));

      // 归架：只在 4/5 之间选，音量乘 0.85 基准。
      bank.setGain(0.5);
      final shelveIndex = await playAndFind(ShelfSoundEvent.shelve);
      expect(shelveIndex == 4 || shelveIndex == 5, isTrue);
      expect(fakes[shelveIndex].resumes, 1);
      expect(_volumeOf(fakes[shelveIndex]), inInclusiveRange(0.85 * 0.5 * 0.94, 0.85 * 0.5 * 1.06));
      expect(fakes[0].resumes + fakes[1].resumes, 4,
          reason: '归架不应动到取书播放器');

      // dispose 后不再播放，也不再创建。
      await bank.dispose();
      expect(fakes.every((f) => f.disposes == 1), isTrue);
      expect(bank.isPreloaded, isFalse);
      await bank.play(ShelfSoundEvent.pull);
      expect(fakes[0].resumes + fakes[1].resumes, 4);
      await bank.preload();
      expect(fakes.length, 6);
    });
  });

  group('AudioService 书架音效', () {
    test('setVolume 同步到书架池；onBookPull / onBookShelve 受 flags.sound 控制并按音量播放',
        () async {
      final fakes = <_FakeAudioPlayer>[];
      final shelf = ShelfSoundBank(
        random: Random(5),
        preloadGap: Duration.zero,
        createPlayer: () async {
          final p = _FakeAudioPlayer();
          fakes.add(p);
          return p;
        },
      );
      final audio = AudioService(random: Random(9), shelfBank: shelf);
      addTearDown(audio.dispose);

      audio.setVolume(0.5);
      expect(shelf.gain, 0.5);

      // 总开关关掉：不预热、不出声。
      await audio.onBookPull(const DebugFlags(sound: false));
      expect(fakes, isEmpty);
      expect(shelf.isPreloaded, isFalse);

      // 书架空闲时预热；随后第一次点书直接命中已预载的播放器。
      await audio.preloadShelf();
      expect(shelf.isPreloaded, isTrue);
      expect(fakes.length, 6);

      await audio.onBookPull(const DebugFlags());
      final pulled = [fakes[0], fakes[1]].where((f) => f.resumes == 1).toList();
      expect(pulled.length, 1);
      expect(_volumeOf(pulled.single), inInclusiveRange(1.0 * 0.5 * 0.94, 1.0 * 0.5 * 1.06));
      expect(fakes[2].resumes + fakes[3].resumes, 0);

      // 封面翻开：走 2/3 的专属播放器。
      await audio.onBookOpen(const DebugFlags());
      final opened = [fakes[2], fakes[3]].where((f) => f.resumes == 1).toList();
      expect(opened.length, 1);
      expect(_volumeOf(opened.single), inInclusiveRange(1.0 * 0.5 * 0.94, 1.0 * 0.5 * 1.06));

      // 改音量后立刻作用于下一声归架。
      audio.setVolume(0.8);
      expect(shelf.gain, 0.8);
      await audio.onBookShelve(const DebugFlags());
      final shelved = [fakes[4], fakes[5]].where((f) => f.resumes == 1).toList();
      expect(shelved.length, 1);
      expect(
        _volumeOf(shelved.single),
        inInclusiveRange(0.85 * 0.8 * 0.94, 0.85 * 0.8 * 1.06),
      );

      // 关掉总开关后两种音效都不再播。
      final before = fakes.fold<int>(0, (sum, f) => sum + f.resumes);
      await audio.onBookPull(const DebugFlags(sound: false));
      await audio.onBookOpen(const DebugFlags(sound: false));
      await audio.onBookShelve(const DebugFlags(sound: false));
      expect(fakes.fold<int>(0, (sum, f) => sum + f.resumes), before);
    });
  });
}
