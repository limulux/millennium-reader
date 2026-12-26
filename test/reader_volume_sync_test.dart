import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_preferences.dart';
import 'package:paper_book_reader/features/reader/reader_screen.dart';
import 'package:paper_book_reader/models/book_data.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _QuietFlags extends DebugFlagsNotifier {
  @override
  DebugFlags build() => const DebugFlags(
      sound: false, haptic: false, ambience: false, lighting: false);
}

/// 只记录两路音量同步调用，不真的创建 / 预热音频播放器。
class _RecordingAudio extends AudioService {
  final List<double> volumes = <double>[];
  final List<double> ambienceVolumes = <double>[];

  @override
  Future<void> init() async {}

  @override
  Future<void> enterReader(DebugFlags flags) async {}

  @override
  void setVolume(double value) {
    volumes.add(value);
    super.setVolume(value);
  }

  @override
  void setAmbienceVolume(double value) {
    ambienceVolumes.add(value);
    super.setAmbienceVolume(value);
  }

  @override
  Future<void> dispose() async {}
}

void main() {
  testWidgets('ReaderScreen：音量偏好分别同步到 setVolume / setAmbienceVolume，互不串路',
      (tester) async {
    SharedPreferences.setMockInitialValues({
      'reader.preferences.v1.motion': false,
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(400, 800);
    addTearDown(tester.view.reset);

    final audio = _RecordingAudio();
    final chapter = ChapterData(
        index: 0,
        title: '测试',
        content: List.filled(200, '窗前的纸页安静地展开，夜色慢慢落下来。').join('\n'));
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

    // 进阅读页 1.75s 后 _warmUpAudio 按偏好同时同步两路音量。
    await tester.pump(const Duration(milliseconds: 1800));
    final baseVol = container.read(readerPreferencesProvider).volume;
    final baseAmb = container.read(readerPreferencesProvider).ambienceVolume;
    expect(baseVol, 0.9);
    expect(baseAmb, 0.8);
    expect(audio.volumes, isNotEmpty);
    expect(audio.ambienceVolumes, isNotEmpty);
    expect(audio.volumes.last, baseVol);
    expect(audio.ambienceVolumes.last, baseAmb);

    // 只改环境音音量：ref.listen 只调 setAmbienceVolume，不动音效音量。
    container
        .read(readerPreferencesProvider.notifier)
        .update(container
            .read(readerPreferencesProvider)
            .copyWith(ambienceVolume: 0.35));
    await tester.pump();
    expect(audio.ambienceVolumes.last, 0.35);
    expect(audio.ambienceGain, 0.35);
    expect(audio.volumes.last, baseVol,
        reason: '只改环境音音量时不应重设音效音量');

    // 只改音效音量：ref.listen 只调 setVolume，不再碰环境音。
    final ambienceCalls = audio.ambienceVolumes.length;
    container
        .read(readerPreferencesProvider.notifier)
        .update(container.read(readerPreferencesProvider).copyWith(volume: 0.4));
    await tester.pump();
    expect(audio.volumes.last, 0.4);
    expect(audio.ambienceVolumes.length, ambienceCalls,
        reason: '只改音效音量时不应调用 setAmbienceVolume');
    expect(audio.ambienceGain, 0.35);

    await tester.pumpWidget(const SizedBox.shrink());
  });
}
