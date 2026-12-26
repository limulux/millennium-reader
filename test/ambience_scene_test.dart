import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/ambience.dart';
import 'package:paper_book_reader/audio/ambience_scene.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_preferences.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

// ———————————————————— MP3 头解析（不依赖额外 package） ————————————————————

const List<int> _mpeg1Bitrates = <int>[
  0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320, 0, //
];
const List<int> _mpeg2Bitrates = <int>[
  0, 8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160, 0, //
];
const List<int> _mpeg1SampleRates = <int>[44100, 48000, 32000, 0];
const List<int> _mpeg2SampleRates = <int>[22050, 24000, 16000, 0];

class _Mp3Info {
  _Mp3Info({
    required this.frames,
    required this.sampleRate,
    required this.channels,
    required this.bitratesKbps,
    required this.durationSeconds,
  });

  final int frames;
  final int sampleRate;
  final int channels;
  final Set<int> bitratesKbps;
  final double durationSeconds;
}

/// 逐帧扫描 MPEG Layer III（CBR 64k / 44.1kHz / mono），累计帧数得时长。
///
/// 跳过 ID3v2 标签与尾部的 ID3v1；遇到不是合法帧头的字节会向后重新同步，
/// 这样即使以后编码器插入别的标签也能读到真实帧数。
_Mp3Info _parseMp3(Uint8List bytes) {
  var offset = 0;
  if (bytes.length > 10 &&
      bytes[0] == 0x49 &&
      bytes[1] == 0x44 &&
      bytes[2] == 0x33) {
    final size = ((bytes[6] & 0x7f) << 21) |
        ((bytes[7] & 0x7f) << 14) |
        ((bytes[8] & 0x7f) << 7) |
        (bytes[9] & 0x7f);
    offset = 10 + size;
    if ((bytes[5] & 0x10) != 0) offset += 10; // footer
  }
  var end = bytes.length;
  if (end >= 128 &&
      bytes[end - 128] == 0x54 &&
      bytes[end - 127] == 0x41 &&
      bytes[end - 126] == 0x47) {
    end -= 128; // ID3v1
  }

  var frames = 0;
  var sampleRate = 0;
  var channels = 0;
  final bitrates = <int>{};
  var guard = 0;
  while (offset + 4 <= end && guard < 1000000) {
    guard++;
    if (bytes[offset] != 0xFF || (bytes[offset + 1] & 0xE0) != 0xE0) {
      offset++;
      continue;
    }
    final versionBits = (bytes[offset + 1] >> 3) & 0x03;
    final layerBits = (bytes[offset + 1] >> 1) & 0x03;
    if (versionBits == 1 || layerBits != 1) {
      offset++;
      continue; // 只认 MPEG1 / MPEG2 / MPEG2.5 的 Layer III
    }
    final mpeg1 = versionBits == 3;
    final bitrateIndex = (bytes[offset + 2] >> 4) & 0x0F;
    final sampleRateIndex = (bytes[offset + 2] >> 2) & 0x03;
    final padding = (bytes[offset + 2] >> 1) & 0x01;
    final channelMode = (bytes[offset + 3] >> 6) & 0x03;
    final bitrateKbps = (mpeg1 ? _mpeg1Bitrates : _mpeg2Bitrates)[bitrateIndex];
    final rate =
        (mpeg1 ? _mpeg1SampleRates : _mpeg2SampleRates)[sampleRateIndex];
    if (bitrateKbps == 0 || rate == 0) {
      offset++;
      continue;
    }
    final frameLength =
        (mpeg1 ? 144 : 72) * bitrateKbps * 1000 ~/ rate + padding;
    if (frameLength < 4 || offset + frameLength > end) break;
    if (sampleRate == 0) sampleRate = rate;
    if (channels == 0) {
      channels = channelMode == 3 ? 1 : 2;
    }
    bitrates.add(bitrateKbps);
    frames++;
    offset += frameLength;
  }
  final samplesPerFrame = sampleRate >= 32000 ? 1152 : 576;
  return _Mp3Info(
    frames: frames,
    sampleRate: sampleRate,
    channels: channels,
    bitratesKbps: bitrates,
    durationSeconds:
        sampleRate == 0 ? 0 : frames * samplesPerFrame / sampleRate,
  );
}

// ———————————————————— 测试替身 ————————————————————

/// 只记录 start / restart 时 mixer 所选场景，不创建真实播放器。
class _RecordingAmbience extends AmbienceMixer {
  _RecordingAmbience() : super(random: Random(7));

  final List<AmbienceScene> scenesAtStart = <AmbienceScene>[];
  final List<AmbienceScene> scenesAtRestart = <AmbienceScene>[];
  int starts = 0;
  int restarts = 0;

  @override
  Future<void> start() async {
    starts++;
    scenesAtStart.add(scene);
  }

  @override
  Future<void> restart() async {
    restarts++;
    scenesAtRestart.add(scene);
  }
}

class _QuietFlags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(
      sound: false, haptic: false, ambience: false, lighting: false);
}

/// 只记录场景同步，不真的创建 / 预热音频播放器。
class _RecordingAudio extends AudioService {
  final List<AmbienceScene> sceneSets = <AmbienceScene>[];

  @override
  Future<void> init() async {}

  @override
  Future<void> enterReader(DebugFlags flags) async {}

  @override
  void setAmbienceScene(AmbienceScene scene) {
    sceneSets.add(scene);
    super.setAmbienceScene(scene);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('内置场景清单', () {
    test('默认 classic，4 个 5 分钟长音频场景，名字/描述/资源齐全且唯一', () {
      expect(AmbienceScene.values.first, AmbienceScene.classic);
      expect(const ReaderPreferences().ambienceScene, AmbienceScene.classic);
      expect(AmbienceScene.fromId(null), AmbienceScene.classic);
      expect(AmbienceScene.fromId('classic'), AmbienceScene.classic);
      expect(AmbienceScene.classic.isClassic, isTrue);
      expect(AmbienceScene.classic.isLongAudio, isFalse,
          reason: 'classic 仍是三层短循环实时混音，不落盘长音频');
      expect(AmbienceScene.classic.asset, isNull);

      final longScenes =
          AmbienceScene.values.where((scene) => scene.isLongAudio).toList();
      expect(longScenes.length, 4, reason: '4 个内置场景（另有 classic）');
      expect(
        longScenes.map((scene) => scene.id).toList(),
        <String>['rain', 'hearth', 'morning', 'library'],
      );

      // 所有场景（含 classic）都有中文名字和一句描述，且不重复。
      for (final scene in AmbienceScene.values) {
        expect(scene.id, scene.name);
        expect(scene.label.trim(), isNotEmpty);
        expect(scene.description.trim(), isNotEmpty);
        expect(scene.description.length, greaterThanOrEqualTo(8));
        expect(scene.label, isNot(contains('?')));
      }
      expect(
        AmbienceScene.values.map((scene) => scene.label).toSet().length,
        AmbienceScene.values.length,
      );
      expect(
        AmbienceScene.values.map((scene) => scene.description).toSet().length,
        AmbienceScene.values.length,
      );

      // 资源 key 唯一、位于 ambience 目录、文件真实存在；pubspec 已整目录声明。
      final assets = longScenes.map((scene) => scene.asset!).toList();
      expect(assets.toSet().length, 4);
      for (final asset in assets) {
        expect(asset, startsWith('audio/ambience/scene_'));
        expect(asset, endsWith('.mp3'));
        final file = File('assets/$asset');
        expect(file.existsSync(), isTrue, reason: '缺少场景音频 $asset');
        expect(file.lengthSync(), greaterThan(1024 * 1024),
            reason: '5 分钟场景不应是空占位文件');
      }
      final pubspec = File('pubspec.yaml').readAsStringSync();
      expect(pubspec, contains('- assets/audio/ambience/'),
          reason: '整目录声明应自动包含新增 mp3');

      // 每个 id 可往返还原。
      for (final scene in AmbienceScene.values) {
        expect(AmbienceScene.fromId(scene.id), scene);
      }
      expect(AmbienceScene.fromId('unknown'), AmbienceScene.classic);
    });

    test('场景 MP3：5:00 左右、单声道 64kbps、体积与总音频 ≤14MB', () {
      final scenes =
          AmbienceScene.values.where((scene) => scene.isLongAudio).toList();
      var sceneBytes = 0;
      for (final scene in scenes) {
        final file = File('assets/${scene.asset!}');
        final bytes = file.readAsBytesSync();
        sceneBytes += bytes.length;
        final info = _parseMp3(bytes);
        expect(info.frames, greaterThan(10000),
            reason: '${scene.id} 应扫到约 1.1 万帧 MP3 数据（实际 ${info.frames}）');
        expect(info.sampleRate, 44100, reason: '${scene.id} 采样率应 44.1kHz');
        expect(info.channels, 1, reason: '${scene.id} 必须是单声道');
        expect(info.bitratesKbps, <int>{64},
            reason: '${scene.id} 应为 CBR 64kbps（实测 ${info.bitratesKbps}）');
        expect(info.durationSeconds, closeTo(300.0, 2.0),
            reason:
                '${scene.id} 时长应约 5:00（实测 ${info.durationSeconds.toStringAsFixed(2)}s）');
      }
      expect(sceneBytes, lessThanOrEqualTo(14 * 1024 * 1024),
          reason:
              '4 个场景总大小应 ≤14MB（实测 ${(sceneBytes / 1048576).toStringAsFixed(2)}MB）');

      // 连同原有翻页 / 书架 / classic 素材，整个 assets/audio 也控制在 14MB 内。
      var audioBytes = 0;
      for (final entity
          in Directory('assets/audio').listSync(recursive: true)) {
        if (entity is File) audioBytes += entity.lengthSync();
      }
      expect(audioBytes, lessThanOrEqualTo(14 * 1024 * 1024),
          reason:
              'assets/audio 合计 ${(audioBytes / 1048576).toStringAsFixed(2)}MB，目标 ≤14MB');
    });
  });

  group('播放架构', () {
    test('AmbienceMixer：classic 不走长音频；自定义源优先于内置场景', () async {
      final mixer = AmbienceMixer(random: Random(1));
      addTearDown(mixer.dispose);

      expect(mixer.scene, AmbienceScene.classic);
      expect(mixer.usesCustom, isFalse);
      expect(mixer.usesBuiltInScene, isFalse);
      expect(mixer.isRunning, isFalse);

      mixer.setScene(AmbienceScene.rain);
      expect(mixer.scene, AmbienceScene.rain);
      expect(mixer.usesBuiltInScene, isTrue, reason: '无自定义源时，场景长音频生效');

      mixer.setCustomSource(AssetSource('audio/ambience/room_loop.wav'));
      expect(mixer.usesCustom, isTrue);
      expect(mixer.usesBuiltInScene, isFalse, reason: '自定义音频优先于内置场景');
      expect(mixer.scene, AmbienceScene.rain,
          reason: '自定义源存在时仍保留上次选择的场景，清掉后可回到它');

      mixer.setCustomSource(null);
      expect(mixer.usesCustom, isFalse);
      expect(mixer.usesBuiltInScene, isTrue);

      mixer.setScene(AmbienceScene.classic);
      expect(mixer.usesBuiltInScene, isFalse,
          reason: 'classic 仍走三层实时混音，不按长音频播放');
    });

    test(
        'AudioService：setAmbienceScene 后 enterReader / refreshAmbience 把场景交给 mixer',
        () async {
      SharedPreferences.setMockInitialValues({});
      final mixer = _RecordingAmbience();
      final audio = AudioService(random: Random(3), ambience: mixer);
      addTearDown(audio.dispose);

      expect(audio.ambienceScene, AmbienceScene.classic);
      expect(mixer.scene, AmbienceScene.classic);

      await audio.enterReader(const DebugFlags());
      expect(mixer.starts, 1);
      expect(mixer.scenesAtStart.single, AmbienceScene.classic,
          reason: '默认仍是纸间风声');

      // 设置页点选场景：先 setAmbienceScene，再 refreshAmbience。
      audio.setAmbienceScene(AmbienceScene.rain);
      expect(mixer.scene, AmbienceScene.rain);
      await audio.refreshAmbience(const DebugFlags());
      expect(mixer.restarts, 1);
      expect(mixer.scenesAtRestart.single, AmbienceScene.rain,
          reason: 'refreshAmbience（试听）必须换成新场景');

      audio.setAmbienceScene(AmbienceScene.hearth);
      await audio.refreshAmbience(const DebugFlags());
      expect(mixer.restarts, 2);
      expect(mixer.scenesAtRestart.last, AmbienceScene.hearth);

      // 环境音关闭时既不启动也不重启，且不覆盖已选场景。
      await audio.enterReader(const DebugFlags(ambience: false));
      await audio.refreshAmbience(const DebugFlags(ambience: false));
      expect(mixer.starts, 1);
      expect(mixer.restarts, 2);
      expect(audio.ambienceScene, AmbienceScene.hearth);

      // 重新进入阅读器：沿用当前场景；即使 mixer 被别处改过，也会重新同步。
      audio.setAmbienceScene(AmbienceScene.library);
      mixer.setScene(AmbienceScene.classic);
      await audio.enterReader(const DebugFlags());
      expect(mixer.starts, 2);
      expect(mixer.scenesAtStart.last, AmbienceScene.library);
      expect(mixer.scene, AmbienceScene.library);

      // refresh 仍然按当前 ambienceVolume 应用 total（别把音量逻辑改坏）。
      audio.setAmbienceVolume(0.35);
      await audio.refreshAmbience(const DebugFlags());
      expect(mixer.total, closeTo(mixer.defaultTotal * 0.35, 1e-9));
      expect(mixer.scenesAtRestart.last, AmbienceScene.library);
    });

    testWidgets('ReaderScreen：持久化场景在预热时同步；改偏好后实时同步给 AudioService',
        (tester) async {
      SharedPreferences.setMockInitialValues({
        'reader.preferences.v1.motion': false,
        'reader.preferences.v1.ambienceScene': 'rain',
      });
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(400, 800);
      addTearDown(tester.view.reset);

      final audio = _RecordingAudio();
      final chapter = ChapterData(
        index: 0,
        title: '测试',
        content: List.filled(200, '窗前的纸页安静地展开，夜色慢慢落下来。').join('\n'),
      );
      final container = ProviderContainer(overrides: [
        debugFlagsProvider.overrideWith(_QuietFlags.new),
        audioServiceProvider.overrideWithValue(audio),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: ThemeData(extensions: const [BookTheme.standard]),
          home: ReaderScreen(
            book: const BookData(id: 1, title: '书', author: '作者'),
            chapter: chapter,
          ),
        ),
      ));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      // 进入阅读页 1.75s 后 _warmUpAudio：把持久化的 rain 同步给 AudioService。
      await tester.pump(const Duration(milliseconds: 1800));
      expect(audio.ambienceScene, AmbienceScene.rain);
      expect(audio.sceneSets, contains(AmbienceScene.rain));

      // 偏好改变（设置页 / 恢复默认都会走这里）：实时同步，且不额外重启。
      final setsBefore = audio.sceneSets.length;
      container.read(readerPreferencesProvider.notifier).update(container
          .read(readerPreferencesProvider)
          .copyWith(ambienceScene: AmbienceScene.hearth));
      await tester.pump();
      expect(audio.ambienceScene, AmbienceScene.hearth);
      expect(audio.sceneSets.last, AmbienceScene.hearth);
      expect(audio.sceneSets.length, setsBefore + 1,
          reason: '只切场景不应重复触发 setAmbienceScene');

      await tester.pumpWidget(const SizedBox.shrink());
    });
  });
}
