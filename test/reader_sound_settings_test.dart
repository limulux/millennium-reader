import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/ambience_scene.dart';
import 'package:paper_book_reader/audio/audio_service.dart';
import 'package:paper_book_reader/debug/debug_flags.dart';
import 'package:paper_book_reader/features/reader/reader_preferences.dart';
import 'package:paper_book_reader/features/reader/reader_settings_sheet.dart';
import 'package:paper_book_reader/theme/paper_texture.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RecordingAudio extends AudioService {
  final List<double> volumes = <double>[];
  final List<double> ambienceVolumes = <double>[];
  final List<AmbienceScene> refreshScenes = <AmbienceScene>[];

  @override
  Future<void> refreshAmbience(DebugFlags flags) async {
    // 只记录「试听刷新时 AudioService 认为当前是哪个场景」，
    // 不真的创建 / 重启音频播放器。
    refreshScenes.add(ambienceScene);
  }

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
}

const ValueKey<String> _sfxSliderKey = ValueKey<String>('sfx-volume-slider');
const ValueKey<String> _ambienceSliderKey =
    ValueKey<String>('ambience-volume-slider');
const ValueKey<String> _shelfSwitchKey = ValueKey<String>('shelf-sound-switch');
const ValueKey<String> _ambienceSwitchKey = ValueKey<String>('ambience-switch');

Finder _sceneTile(AmbienceScene scene) =>
    find.byKey(ValueKey<String>('ambience-scene-${scene.id}'));

Finder _checkIn(AmbienceScene scene) => find.descendant(
      of: _sceneTile(scene),
      matching: find.byIcon(Icons.check_circle_rounded),
    );

InkWell _tileInk(WidgetTester tester, AmbienceScene scene) =>
    tester.widget<InkWell>(find.descendant(
      of: _sceneTile(scene),
      matching: find.byType(InkWell),
    ));

Finder _switchFor(Key rowKey) => find.descendant(
      of: find.byKey(rowKey),
      matching: find.byType(Switch),
    );

Widget _app(AudioService audio) => ProviderScope(
      overrides: [audioServiceProvider.overrideWithValue(audio)],
      child: const MaterialApp(home: Scaffold(body: ReaderSettingsSheet())),
    );

/// 给「交互 + 顺序」类测试一个足够高的视口，让整个声音 tab 都构建出来。
void _useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(800, 1500);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _openSoundTab(WidgetTester tester,
    {required AudioService audio,
    Map<String, Object> prefs = const <String, Object>{}}) async {
  SharedPreferences.setMockInitialValues(prefs);
  await tester.pumpWidget(_app(audio));
  await tester.pump();
  await tester.tap(find.text('声音触感'));
  await tester.pump();
}

void main() {
  testWidgets('声音触感：两条独立音量滑杆；开关与音量写偏好且各自只同步一路', (tester) async {
    _useTallViewport(tester);
    final audio = _RecordingAudio();
    addTearDown(audio.dispose);
    await _openSoundTab(tester, audio: audio, prefs: {
      // 环境音打开 → 环境音音量可调。
      'reader.preferences.v1.ambience': true,
    });

    expect(find.text('翻页声音'), findsOneWidget);
    expect(find.text('取书 / 归架音效'), findsOneWidget);
    expect(find.text('从书架抽出、放回时的轻响'), findsOneWidget);
    expect(find.text('声音音量'), findsOneWidget);
    expect(find.text('翻页 / 取书 / 合书，统一调节'), findsOneWidget);
    expect(find.textContaining('环境音，统一调节'), findsNothing,
        reason: '「声音音量」的说明不再包含环境音');
    expect(find.text('环境音音量'), findsOneWidget);
    expect(find.text('内置场景 / 自定义音频，独立调节'), findsOneWidget);
    expect(find.byType(Slider), findsNWidgets(2),
        reason: '声音触感 tab 现在有两条独立音量滑杆');
    expect(find.byKey(_sfxSliderKey), findsOneWidget);
    expect(find.byKey(_ambienceSliderKey), findsOneWidget);

    // 场景区块也在这个 tab 里，5 个场景（classic + 4 个 5 分钟场景）都列出来。
    expect(find.text('内置场景'), findsOneWidget);
    for (final scene in AmbienceScene.values) {
      expect(_sceneTile(scene), findsOneWidget);
      expect(find.text(scene.label), findsOneWidget);
      expect(find.text(scene.description), findsOneWidget);
    }

    final container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderSettingsSheet)));

    // 取书 / 归架开关写入偏好。
    final shelfSwitch = _switchFor(_shelfSwitchKey);
    expect(shelfSwitch, findsOneWidget);
    expect(tester.widget<Switch>(shelfSwitch).value, isTrue);
    await tester.tap(shelfSwitch);
    await tester.pump();
    expect(tester.widget<Switch>(shelfSwitch).value, isFalse);
    expect(
      (await SharedPreferences.getInstance())
          .getBool('reader.preferences.v1.shelfSound'),
      isFalse,
    );
    expect(container.read(readerPreferencesProvider).shelfSound, isFalse);
    await tester.tap(shelfSwitch);
    await tester.pump();
    expect(tester.widget<Switch>(shelfSwitch).value, isTrue);
    expect(container.read(readerPreferencesProvider).shelfSound, isTrue);

    final sfxSlider = find.byKey(_sfxSliderKey);
    final ambienceSlider = find.byKey(_ambienceSliderKey);

    // 声音音量：拖动即时 setVolume，松手落盘；不碰环境音。
    tester.widget<Slider>(sfxSlider).onChanged!(0.3);
    await tester.pump();
    expect(audio.volumes, contains(0.3), reason: '拖动中就应该把新音量推给 AudioService');
    expect(audio.ambienceVolumes, isEmpty,
        reason: '拖声音音量不应调用 setAmbienceVolume');
    tester.widget<Slider>(sfxSlider).onChangeEnd!(0.3);
    await tester.pump();
    expect(
      (await SharedPreferences.getInstance())
          .getDouble('reader.preferences.v1.volume'),
      0.3,
    );
    expect(container.read(readerPreferencesProvider).volume, 0.3);
    expect(container.read(readerPreferencesProvider).ambienceVolume, 0.8);
    expect(audio.volumes.last, 0.3);
    expect(audio.bank.gain, 0.3);
    expect(audio.shelf.gain, 0.3);
    expect(audio.ambienceGain, 0.8, reason: '声音音量不影响环境音增益');

    // 环境音音量：拖动即时 setAmbienceVolume，松手落盘；不碰音效音量。
    expect(tester.widget<Slider>(ambienceSlider).onChanged, isNotNull);
    tester.widget<Slider>(ambienceSlider).onChanged!(0.4);
    await tester.pump();
    expect(audio.ambienceVolumes, contains(0.4));
    expect(audio.ambienceGain, 0.4);
    expect(
        audio.ambience.total, closeTo(audio.ambience.defaultTotal * 0.4, 1e-9));
    expect(audio.volumes.last, 0.3, reason: '拖环境音音量不应再调用 setVolume');
    tester.widget<Slider>(ambienceSlider).onChangeEnd!(0.4);
    await tester.pump();
    expect(
      (await SharedPreferences.getInstance())
          .getDouble('reader.preferences.v1.ambienceVolume'),
      0.4,
    );
    expect(container.read(readerPreferencesProvider).ambienceVolume, 0.4);
    expect(container.read(readerPreferencesProvider).volume, 0.3,
        reason: '两路音量互不影响');
    expect(audio.volumes.last, 0.3);
    expect(audio.bank.gain, 0.3, reason: '环境音音量不改变翻页池增益');
    expect(audio.shelf.gain, 0.3, reason: '环境音音量不改变书架池增益');

    // 位置：声音音量在环境音开关之前；场景列表在开关之后、环境音音量之前。
    final sfxY = tester.getCenter(sfxSlider).dy;
    final ambienceSwitchY = tester.getCenter(find.text('环境音')).dy;
    final scenesY = tester.getCenter(_sceneTile(AmbienceScene.rain)).dy;
    final ambienceSliderY = tester.getCenter(ambienceSlider).dy;
    expect(sfxY, lessThan(ambienceSwitchY));
    expect(ambienceSwitchY, lessThan(scenesY));
    expect(scenesY, lessThan(ambienceSliderY));
  });

  testWidgets('全部声音关闭时两条滑杆都禁用，场景仍可见但不可选/置灰；打开环境音后恢复', (tester) async {
    _useTallViewport(tester);
    final audio = _RecordingAudio();
    addTearDown(audio.dispose);
    await _openSoundTab(tester, audio: audio, prefs: {
      'reader.preferences.v1.sound': false,
      'reader.preferences.v1.ambience': false,
      'reader.preferences.v1.shelfSound': false,
    });

    final sfxSlider = find.byKey(_sfxSliderKey);
    final ambienceSlider = find.byKey(_ambienceSliderKey);
    expect(tester.widget<Slider>(sfxSlider).onChanged, isNull,
        reason: '翻页 / 取书归架全关时没有可调的音量对象');
    expect(tester.widget<Slider>(ambienceSlider).onChanged, isNull,
        reason: '环境音关闭时环境音音量置灰');

    // 场景列表仍然完整可见（名字 + 描述），但不可点、整块置灰。
    expect(find.text('内置场景'), findsOneWidget);
    expect(find.text('打开环境音后可选'), findsOneWidget);
    for (final scene in AmbienceScene.values) {
      expect(_sceneTile(scene), findsOneWidget,
          reason: '关闭时仍可看 ${scene.label}');
      expect(find.text(scene.label), findsOneWidget);
      expect(find.text(scene.description), findsOneWidget);
      expect(_tileInk(tester, scene).onTap, isNull,
          reason: '环境音关闭时 ${scene.label} 不可选');
      final opacity = tester.widget<Opacity>(find.descendant(
        of: _sceneTile(scene),
        matching: find.byType(Opacity),
      ));
      expect(opacity.opacity, lessThan(1.0), reason: '${scene.label} 应置灰');
    }
    // 点不可选的场景：偏好与试听都不动。
    await tester.tap(_sceneTile(AmbienceScene.rain));
    await tester.pump();
    expect(audio.refreshScenes, isEmpty);
    expect(audio.ambienceScene, AmbienceScene.classic);

    await tester.tap(_switchFor(_shelfSwitchKey));
    await tester.pump();
    expect(tester.widget<Slider>(sfxSlider).onChanged, isNotNull,
        reason: '取书 / 归架音效打开后，声音音量应可调');
    expect(tester.widget<Slider>(ambienceSlider).onChanged, isNull,
        reason: '打开取书 / 归架音效不应让环境音音量变可调');
    expect(_tileInk(tester, AmbienceScene.rain).onTap, isNull,
        reason: '打开取书 / 归架音效不应解除场景禁用');

    await tester.tap(_switchFor(_ambienceSwitchKey));
    await tester.pump();
    expect(tester.widget<Slider>(ambienceSlider).onChanged, isNotNull,
        reason: '环境音打开后，环境音音量应可调');
    expect(tester.widget<Slider>(sfxSlider).onChanged, isNotNull);
    expect(_tileInk(tester, AmbienceScene.rain).onTap, isNotNull,
        reason: '环境音打开后场景可选');
    expect(find.text('点选即保存，并立即试听'), findsOneWidget);
  });

  testWidgets('场景选择：点选即保存偏好 + 立即 refreshAmbience 试听；选中态跟着切换', (tester) async {
    _useTallViewport(tester);
    final audio = _RecordingAudio();
    addTearDown(audio.dispose);
    await _openSoundTab(tester, audio: audio, prefs: {
      'reader.preferences.v1.ambience': true,
    });

    final container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderSettingsSheet)));

    // 默认 classic「纸间风声」选中。
    expect(container.read(readerPreferencesProvider).ambienceScene,
        AmbienceScene.classic);
    expect(_checkIn(AmbienceScene.classic), findsOneWidget);
    expect(_checkIn(AmbienceScene.rain), findsNothing);

    // 点「雨夜书房」：保存 → 立即试听（refreshAmbience 拿到 rain）。
    await tester.tap(_sceneTile(AmbienceScene.rain));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(readerPreferencesProvider).ambienceScene,
        AmbienceScene.rain);
    expect(
      (await SharedPreferences.getInstance())
          .getString('reader.preferences.v1.ambienceScene'),
      'rain',
    );
    expect(audio.ambienceScene, AmbienceScene.rain,
        reason: '点选后 AudioService 也切到新场景');
    expect(audio.refreshScenes, <AmbienceScene>[AmbienceScene.rain],
        reason: '点选即 refreshAmbience 立即试听');
    expect(_checkIn(AmbienceScene.rain), findsOneWidget);
    expect(_checkIn(AmbienceScene.classic), findsNothing);
    expect(find.text('正在试听：雨夜书房'), findsOneWidget);

    // 再点「旧图书馆」：依次切换并再次试听。
    await tester.tap(_sceneTile(AmbienceScene.library));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(container.read(readerPreferencesProvider).ambienceScene,
        AmbienceScene.library);
    expect(audio.refreshScenes,
        <AmbienceScene>[AmbienceScene.rain, AmbienceScene.library]);
    expect(_checkIn(AmbienceScene.library), findsOneWidget);
    expect(_checkIn(AmbienceScene.rain), findsNothing);
  });

  testWidgets('自定义音频优先：场景提示切换；点场景会清掉自定义源并切回内置试听', (tester) async {
    _useTallViewport(tester);
    final audio = _RecordingAudio();
    addTearDown(audio.dispose);
    await _openSoundTab(tester, audio: audio, prefs: {
      'reader.preferences.v1.ambience': true,
      // 只放名字（不写文件名）即可让 UI 认为存在自定义音频；
      // clearCustomAmbience 在无文件 key 时不会碰 path_provider。
      'reader.ambience.custom.v1': '我的雨声.mp3',
    });
    await tester.pump();

    expect(find.text('自定义环境音'), findsOneWidget);
    expect(find.text('我的雨声.mp3'), findsOneWidget);
    expect(find.text('恢复内置'), findsOneWidget);
    expect(find.text('更换'), findsOneWidget);
    expect(find.text('正在播放自定义音频 · 点选场景切回内置试听'), findsOneWidget);

    await tester.tap(_sceneTile(AmbienceScene.hearth));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // 自定义源被清掉，回到刚点的内置场景。
    final raw = await SharedPreferences.getInstance();
    expect(raw.getString('reader.ambience.custom.v1'), isNull);
    expect(find.text('自定义音频'), findsOneWidget);
    expect(find.text('我的雨声.mp3'), findsNothing);
    expect(find.text('恢复内置'), findsNothing);
    expect(find.text('选择音频'), findsOneWidget);
    expect(find.text('点选即保存，并立即试听'), findsOneWidget);
    expect(audio.refreshScenes, <AmbienceScene>[AmbienceScene.hearth]);

    final container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderSettingsSheet)));
    expect(container.read(readerPreferencesProvider).ambienceScene,
        AmbienceScene.hearth);
  });

  testWidgets('「恢复内置」清掉自定义源并回到当前所选场景试听', (tester) async {
    _useTallViewport(tester);
    final audio = _RecordingAudio();
    addTearDown(audio.dispose);
    await _openSoundTab(tester, audio: audio, prefs: {
      'reader.preferences.v1.ambience': true,
      'reader.preferences.v1.ambienceScene': 'morning',
      'reader.ambience.custom.v1': '我的雨声.mp3',
    });
    await tester.pump();
    expect(find.text('自定义环境音'), findsOneWidget);

    await tester.tap(find.text('恢复内置'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    final raw = await SharedPreferences.getInstance();
    expect(raw.getString('reader.ambience.custom.v1'), isNull);
    expect(raw.getString('reader.preferences.v1.ambienceScene'), 'morning',
        reason: '恢复内置不应重置已选场景');
    expect(audio.refreshScenes, <AmbienceScene>[AmbienceScene.morning],
        reason: '「恢复内置」回到当前所选场景 → 晨光窗边');
    expect(audio.ambienceScene, AmbienceScene.morning);
    expect(find.text('自定义音频'), findsOneWidget);
    expect(find.text('恢复内置'), findsNothing);
  });

  testWidgets('小屏 360×640：场景可滚动可选、两条音量滑杆与触觉反馈都可达且不溢出', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final audio = _RecordingAudio();
    addTearDown(audio.dispose);
    await _openSoundTab(tester, audio: audio, prefs: {
      'reader.preferences.v1.ambience': true,
    });
    expect(find.text('取书 / 归架音效'), findsOneWidget);
    expect(find.text('声音音量'), findsOneWidget);
    expect(find.byKey(_sfxSliderKey), findsOneWidget);
    expect(find.text('内置场景'), findsOneWidget);

    // 向下滚动到最后一个场景（旧图书馆）→ 可点、不溢出。
    await tester.dragUntilVisible(_sceneTile(AmbienceScene.library),
        find.byType(ListView), const Offset(0, -160));
    await tester.pump();
    expect(_sceneTile(AmbienceScene.library), findsOneWidget);
    await tester.tap(_sceneTile(AmbienceScene.library));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(audio.refreshScenes, <AmbienceScene>[AmbienceScene.library]);
    expect(tester.takeException(), isNull);

    await tester.dragUntilVisible(find.byKey(_ambienceSliderKey),
        find.byType(ListView), const Offset(0, -160));
    await tester.pump();
    expect(find.byKey(_ambienceSliderKey), findsOneWidget);
    // 小屏滚动后上面的声音音量滑杆可能已被回收；此时环境音滑杆可见可调即可
    // （两条滑杆同屏的情况由高视口测试覆盖）。
    expect(tester.widget<Slider>(find.byKey(_ambienceSliderKey)).onChanged,
        isNotNull);
    expect(tester.takeException(), isNull);

    await tester.dragUntilVisible(
        find.text('触觉反馈'), find.byType(ListView), const Offset(0, -120));
    await tester.pump();
    expect(find.text('触觉反馈'), findsOneWidget);
    expect(find.text('环境音音量'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('阅读外观：纸纹区横向滚动容纳全部纸纹（10+ 也不溢出），可点选落盘', (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final audio = _RecordingAudio();
    addTearDown(audio.dispose);
    await tester.pumpWidget(_app(audio));
    await tester.pump();

    expect(find.text('纸张质感'), findsOneWidget);
    expect(find.textContaining('左右滑动查看更多'), findsOneWidget);
    final list = find.byKey(const ValueKey<String>('paper-texture-list'));
    expect(list, findsOneWidget);
    expect(tester.takeException(), isNull);

    // 第一张可见；最后一张（10+ 时也在末尾）横向滚过去能找到并点选。
    final first = PaperTexture.values.first;
    expect(find.byKey(ValueKey<String>('paper-texture-${first.name}')),
        findsOneWidget);
    final last = PaperTexture.values.last;
    final horizontal =
        find.descendant(of: list, matching: find.byType(Scrollable));
    await tester.scrollUntilVisible(
      find.byKey(ValueKey<String>('paper-texture-${last.name}')),
      120,
      scrollable: horizontal,
    );
    await tester.pump();
    expect(tester.takeException(), isNull,
        reason: '${PaperTexture.values.length} 种纸纹横排不应溢出');
    await tester
        .tap(find.byKey(ValueKey<String>('paper-texture-${last.name}')));
    await tester.pump();
    final container = ProviderScope.containerOf(
        tester.element(find.byType(ReaderSettingsSheet)));
    expect(container.read(readerPreferencesProvider).texture, last);
    expect(
      (await SharedPreferences.getInstance())
          .getInt('reader.preferences.v1.texture'),
      last.index,
    );
    expect(tester.takeException(), isNull);

    // 也确认同属阅读外观的字号/行距还在（没有被横向列表挤掉）。
    await tester.dragUntilVisible(
        find.text('纸面光影'), find.byType(ListView), const Offset(0, -120));
    await tester.pump();
    expect(find.text('纸面光影'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
