import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/audio/ambience_scene.dart';
import 'package:paper_book_reader/features/reader/reader_preferences.dart';
import 'package:paper_book_reader/theme/book_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('阅读偏好保存后可恢复并应用到版式', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    final controller = container.read(readerPreferencesProvider.notifier);
    await Future<void>.delayed(Duration.zero);
    controller.update(const ReaderPreferences(
      fontSize: 22,
      lineHeight: 1.9,
      tone: PaperTone.night,
      motion: false,
      sound: false,
      volume: 0.35,
      ambienceVolume: 0.45,
    ));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    container.dispose();

    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    restored.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    final prefs = restored.read(readerPreferencesProvider);
    expect(prefs.fontSize, 22);
    expect(prefs.lineHeight, 1.9);
    expect(prefs.tone, PaperTone.night);
    expect(prefs.sound, isFalse);
    expect(prefs.volume, 0.35);
    expect(prefs.ambienceVolume, 0.45);
    expect(prefs.motion, isFalse);
    final theme = prefs.apply(BookTheme.standard);
    expect(theme.bodySize, 22);
    expect(theme.paper, isNot(BookTheme.standard.paper));
    expect(theme.layoutSignature, isNot(BookTheme.standard.layoutSignature));
  });

  test('新用户默认：音效音量 0.9、环境音音量 0.8、取书 / 归架音效开启', () async {
    SharedPreferences.setMockInitialValues({});
    expect(const ReaderPreferences().volume, 0.9);
    expect(const ReaderPreferences().ambienceVolume, 0.8);
    expect(const ReaderPreferences().shelfSound, isTrue);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    final prefs = container.read(readerPreferencesProvider);
    expect(prefs.volume, 0.9);
    expect(prefs.ambienceVolume, 0.8);
    expect(prefs.shelfSound, isTrue);
  });

  test('旧用户已保存的 0.75 音量保留；取书 / 归架开关关闭后持久化', () async {
    SharedPreferences.setMockInitialValues({
      'reader.preferences.v1.volume': 0.75,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    final loaded = container.read(readerPreferencesProvider);
    expect(loaded.volume, 0.75, reason: '旧用户保存过的音量不应被新默认值覆盖');
    expect(loaded.shelfSound, isTrue);

    container
        .read(readerPreferencesProvider.notifier)
        .update(loaded.copyWith(shelfSound: false));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final raw = await SharedPreferences.getInstance();
    expect(raw.getBool('reader.preferences.v1.shelfSound'), isFalse);
    expect(raw.getDouble('reader.preferences.v1.volume'), 0.75);

    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    restored.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    expect(restored.read(readerPreferencesProvider).shelfSound, isFalse);
    expect(restored.read(readerPreferencesProvider).volume, 0.75);
  });

  test('环境音音量独立保存 / 恢复：只改 ambienceVolume 不碰 volume，旧用户缺省为 0.8', () async {
    SharedPreferences.setMockInitialValues({
      'reader.preferences.v1.volume': 0.75,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    final loaded = container.read(readerPreferencesProvider);
    expect(loaded.ambienceVolume, 0.8, reason: '旧用户没有该 key 时用新默认值');
    expect(loaded.volume, 0.75, reason: '加载环境音音量不应改到音效音量');

    container
        .read(readerPreferencesProvider.notifier)
        .update(loaded.copyWith(ambienceVolume: 0.35));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final raw = await SharedPreferences.getInstance();
    expect(raw.getDouble('reader.preferences.v1.ambienceVolume'), 0.35);
    expect(raw.getDouble('reader.preferences.v1.volume'), 0.75,
        reason: '只改环境音音量，不应重写音效音量为别的值');
    expect(container.read(readerPreferencesProvider).volume, 0.75);

    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    restored.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    expect(restored.read(readerPreferencesProvider).ambienceVolume, 0.35);
    expect(restored.read(readerPreferencesProvider).volume, 0.75);
  });

  test('取书 / 归架开关不影响书页主题（不参与 apply）', () {
    final on =
        const ReaderPreferences(shelfSound: true).apply(BookTheme.standard);
    final off =
        const ReaderPreferences(shelfSound: false).apply(BookTheme.standard);
    expect(off.layoutSignature, on.layoutSignature);
    expect(off.paper, on.paper);
    expect(off.ink, on.ink);
    // 两路音量也只影响声音，不影响书页外观。
    final quiet = const ReaderPreferences(volume: 0.1, ambienceVolume: 0.1)
        .apply(BookTheme.standard);
    final loud = const ReaderPreferences(volume: 1.0, ambienceVolume: 1.0)
        .apply(BookTheme.standard);
    expect(quiet.layoutSignature, loud.layoutSignature);
    expect(quiet.paper, loud.paper);
  });

  test('ambienceScene：默认 classic（含旧用户缺省），切换后持久化并可恢复', () async {
    SharedPreferences.setMockInitialValues({});
    expect(const ReaderPreferences().ambienceScene, AmbienceScene.classic);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    final loaded = container.read(readerPreferencesProvider);
    expect(loaded.ambienceScene, AmbienceScene.classic,
        reason: '旧用户没有 ambienceScene key 时保持原来的纸间风声');

    final before = loaded.copyWith(volume: 0.62, ambienceVolume: 0.44);
    container
        .read(readerPreferencesProvider.notifier)
        .update(before.copyWith(ambienceScene: AmbienceScene.rain));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);

    final raw = await SharedPreferences.getInstance();
    expect(raw.getString('reader.preferences.v1.ambienceScene'), 'rain');
    expect(container.read(readerPreferencesProvider).ambienceScene,
        AmbienceScene.rain);
    final after = container.read(readerPreferencesProvider);
    expect(after.volume, 0.62, reason: '只换场景不应动音效音量');
    expect(after.ambienceVolume, 0.44, reason: '只换场景不应动环境音音量');
    expect(after.copyWith(volume: 0.3).ambienceScene, AmbienceScene.rain,
        reason: 'copyWith 其他字段时保留场景');

    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    restored.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    expect(restored.read(readerPreferencesProvider).ambienceScene,
        AmbienceScene.rain);
    expect(restored.read(readerPreferencesProvider).volume, 0.62);

    // 每个内置场景都能以 id 往返。
    for (final scene in AmbienceScene.values) {
      expect(AmbienceScene.fromId(scene.id), scene);
    }
  });

  test('ambienceScene：未知 / 损坏的 id 回落 classic，不崩', () async {
    SharedPreferences.setMockInitialValues({
      'reader.preferences.v1.ambienceScene': 'no-such-scene',
      'reader.preferences.v1.volume': 0.7,
    });
    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    final prefs = container.read(readerPreferencesProvider);
    expect(prefs.ambienceScene, AmbienceScene.classic);
    expect(prefs.volume, 0.7);
    expect(AmbienceScene.fromId(null), AmbienceScene.classic);
    expect(AmbienceScene.fromId(''), AmbienceScene.classic);
  });

  test('volumeKeys：默认开启（旧用户缺省也开启），关闭后持久化并可恢复', () async {
    SharedPreferences.setMockInitialValues({});
    expect(const ReaderPreferences().volumeKeys, isTrue);

    final container = ProviderContainer();
    addTearDown(container.dispose);
    container.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    final loaded = container.read(readerPreferencesProvider);
    expect(loaded.volumeKeys, isTrue,
        reason: '旧用户没有 volumeKeys key 时默认开启音量键翻页');

    container
        .read(readerPreferencesProvider.notifier)
        .update(loaded.copyWith(volumeKeys: false, fontSize: 21));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    final raw = await SharedPreferences.getInstance();
    expect(raw.getBool('reader.preferences.v1.volumeKeys'), isFalse);
    final after = container.read(readerPreferencesProvider);
    expect(after.volumeKeys, isFalse);
    expect(after.fontSize, 21, reason: '只关音量键翻页不应动其他偏好');
    expect(after.copyWith(volume: 0.4).volumeKeys, isFalse,
        reason: 'copyWith 其他字段时保留 volumeKeys');

    final restored = ProviderContainer();
    addTearDown(restored.dispose);
    restored.read(readerPreferencesProvider);
    await Future<void>.delayed(Duration.zero);
    expect(restored.read(readerPreferencesProvider).volumeKeys, isFalse);
    expect(restored.read(readerPreferencesProvider).fontSize, 21);

    // 再打开也持久化。
    container.read(readerPreferencesProvider.notifier).update(
        container.read(readerPreferencesProvider).copyWith(volumeKeys: true));
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(
      (await SharedPreferences.getInstance())
          .getBool('reader.preferences.v1.volumeKeys'),
      isTrue,
    );
  });
}
