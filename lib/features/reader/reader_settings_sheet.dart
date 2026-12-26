import 'package:file_selector/file_selector.dart';
import 'package:flutter/gestures.dart'
    show GestureBinding, PointerScrollEvent, PointerSignalEvent;
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../audio/ambience_store.dart';
import '../../audio/ambience_scene.dart';
import '../../audio/audio_service.dart';
import '../../debug/debug_flags.dart';
import '../../theme/book_theme.dart';
import '../../theme/paper_texture.dart';
import 'reader_preferences.dart';
import 'reader_ui.dart';

part 'reader_settings_widgets.dart';

class ReaderSettingsSheet extends ConsumerStatefulWidget {
  const ReaderSettingsSheet(
      {super.key,
      this.landscapeLocked = false,
      this.onToggleOrientation,
      this.onHideChrome});
  final bool landscapeLocked;
  final VoidCallback? onToggleOrientation;
  final VoidCallback? onHideChrome;

  @override
  ConsumerState<ReaderSettingsSheet> createState() =>
      _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends ConsumerState<ReaderSettingsSheet> {
  int _section = 0;
  double? _size, _height, _volume, _ambienceVolume;
  String? _ambienceName;
  bool _ambienceBusy = false;
  final ScrollController _textureScroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _loadAmbienceName();
  }

  @override
  void dispose() {
    _textureScroll.dispose();
    super.dispose();
  }

  /// 桌面端：鼠标滚轮悬停在横向纸纹条上时，把纵向滚轮转成横向滚动。
  /// 默认的 Scrollable 在横向上只吃 scrollDelta.dx，纵向滚轮会直接漏给
  /// 外面的设置列表（变成上下滚动设置页），纸纹条依然“划不动”。
  /// 在 pointerSignalResolver 里抢在父列表之前注册，滚轮只滚纸纹。
  void _onTexturePointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final delta =
        event.scrollDelta.dy != 0 ? event.scrollDelta.dy : event.scrollDelta.dx;
    if (delta == 0) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (_) {
      if (!_textureScroll.hasClients) return;
      final pos = _textureScroll.position;
      if (!pos.hasPixels || !pos.hasContentDimensions) return;
      pos.pointerScroll(delta);
    });
  }

  Future<void> _loadAmbienceName() async {
    final name = await customAmbienceName();
    if (mounted) setState(() => _ambienceName = name);
  }

  void _update(ReaderPreferences value) =>
      ref.read(readerPreferencesProvider.notifier).update(value);

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  DebugFlags get _effectiveFlags {
    final flags = ref.read(debugFlagsProvider);
    final prefs = ref.read(readerPreferencesProvider);
    return flags.copyWith(
      sound: flags.sound && prefs.sound,
      haptic: flags.haptic && prefs.haptic,
      ambience: flags.ambience && prefs.ambience,
      lighting: flags.lighting && prefs.lighting,
    );
  }

  Future<void> _refreshAmbienceAudio() async {
    try {
      final audio = ref.read(audioServiceProvider);
      // 以当前偏好为准同步场景：选场景、恢复内置、恢复默认后重新试听时，
      // 即使 AudioService 还停在旧场景，刷新后也一定是用户当前选的那个。
      audio.setAmbienceScene(ref.read(readerPreferencesProvider).ambienceScene);
      await audio.refreshAmbience(_effectiveFlags);
    } catch (e) {
      debugPrint('切换环境音失败 $e');
    }
  }

  /// 选一个本地音频文件作为环境音。
  Future<void> _pickAmbience() async {
    if (_ambienceBusy) return;
    setState(() => _ambienceBusy = true);
    try {
      final file = await openFile(acceptedTypeGroups: const [
        XTypeGroup(
          label: '音频文件',
          extensions: [
            'mp3',
            'wav',
            'm4a',
            'aac',
            'ogg',
            'oga',
            'flac',
            'opus'
          ],
          mimeTypes: ['audio/*'],
        ),
      ]);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      if (!mounted) return;
      if (bytes.length > 25 * 1024 * 1024) {
        _toast('音频文件过大（超过 25MB），换一首短一点的吧');
        return;
      }
      final name = ambienceDisplayName(file.name);
      await saveCustomAmbience(bytes, name);
      if (!mounted) return;
      setState(() => _ambienceName = name);
      _toast('已更换环境音：$name');
      final current = ref.read(readerPreferencesProvider);
      if (!current.ambience) {
        // 选完环境音直接打开开关，新声音马上响起。
        _update(current.copyWith(ambience: true));
      } else {
        await _refreshAmbienceAudio();
      }
    } catch (e) {
      _toast('更换环境音失败：$e');
    } finally {
      if (mounted) setState(() => _ambienceBusy = false);
    }
  }

  Future<void> _resetAmbience() async {
    if (_ambienceBusy) return;
    setState(() => _ambienceBusy = true);
    try {
      await clearCustomAmbience();
      if (!mounted) return;
      setState(() => _ambienceName = null);
      _toast('已恢复内置环境音');
      await _refreshAmbienceAudio();
    } catch (e) {
      _toast('恢复内置环境音失败：$e');
    } finally {
      if (mounted) setState(() => _ambienceBusy = false);
    }
  }

  /// 选一个内置场景：保存偏好 + 清掉自定义源（若存在）+ 立即试听。
  ///
  /// 自定义音频存在时它优先于内置场景，所以点选场景意味着「切回内置」；
  /// 若想再听自定义音频，用下面的「选择音频 / 更换」重新指定即可。
  Future<void> _selectScene(AmbienceScene scene) async {
    if (_ambienceBusy) return;
    final current = ref.read(readerPreferencesProvider);
    if (!current.ambience) return; // 环境音关闭时场景不可选
    setState(() => _ambienceBusy = true);
    try {
      ref.read(audioServiceProvider).setAmbienceScene(scene);
      // 读一次存储判断是否真的存在自定义音频（不只看可能还没加载完的 _ambienceName）。
      final hasCustom =
          _ambienceName != null || await readCustomAmbience() != null;
      if (hasCustom) {
        await clearCustomAmbience();
        if (mounted) setState(() => _ambienceName = null);
      }
      // 点选即保存：先落偏好再做试听刷新；ReaderScreen 的 listen 会把
      // 选择同步给 AudioService（与这里 setAmbienceScene 是同一个值）。
      _update(current.copyWith(ambienceScene: scene, ambience: true));
      _toast('正在试听：${scene.label}');
      await _refreshAmbienceAudio();
    } catch (e) {
      _toast('切换环境音场景失败：$e');
    } finally {
      if (mounted) setState(() => _ambienceBusy = false);
    }
  }

  Future<void> _reset() async {
    final theme = bookThemeOf(context);
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              backgroundColor: theme.sheet,
              surfaceTintColor: Colors.transparent,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(18)),
              title: Text('恢复默认设置？',
                  style: TextStyle(
                      color: theme.ink,
                      fontSize: 18,
                      fontWeight: FontWeight.w600)),
              content: Text('字号、纸色、翻页和声音设置将恢复默认。',
                  style: TextStyle(
                      color: theme.inkFaint, fontSize: 13.5, height: 1.6)),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    style:
                        TextButton.styleFrom(foregroundColor: theme.inkFaint),
                    child: const Text('取消')),
                TextButton(
                    onPressed: () => Navigator.pop(context, true),
                    style: TextButton.styleFrom(foregroundColor: theme.accent),
                    child: const Text('恢复默认')),
              ],
            ));
    if (!mounted || confirmed != true) return;
    setState(() {
      _size = null;
      _height = null;
      _volume = null;
      _ambienceVolume = null;
    });
    _update(const ReaderPreferences());
  }

  @override
  Widget build(BuildContext context) {
    final p = ref.watch(readerPreferencesProvider);
    final theme = bookThemeOf(context);
    return Column(children: [
      PaperHandle(theme: theme),
      SheetHeader(
        theme: theme,
        title: '阅读设置',
        subtitle: '调整后背后书页立即生效',
        trailing: TextButton(
          onPressed: _reset,
          style: TextButton.styleFrom(
              foregroundColor: theme.inkFaint,
              textStyle: const TextStyle(fontSize: 12.5),
              padding: const EdgeInsets.symmetric(horizontal: 10)),
          child: const Text('恢复默认'),
        ),
        onClose: () => Navigator.pop(context),
      ),
      SheetTabs(
        theme: theme,
        labels: const ['阅读外观', '翻页', '声音触感'],
        index: _section,
        onChanged: (i) => setState(() => _section = i),
      ),
      Expanded(
        child: ListView(
          // 换分类时回到顶部，避免沿用上一页的滚动位置。
          key: ValueKey<int>(_section),
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 28),
          children: [
            if (_section == 0) ..._appearance(theme, p),
            if (_section == 1) ..._turning(theme, p),
            if (_section == 2) ..._sound(theme, p),
          ],
        ),
      ),
    ]);
  }

  // ———————————————————— 阅读外观 ————————————————————

  List<Widget> _appearance(BookTheme theme, ReaderPreferences p) {
    const tones = <(PaperTone, String, Color, Color)>[
      (PaperTone.warm, '暖纸', Color(0xFFF4EFE4), Color(0xFF2A2622)),
      (PaperTone.ivory, '象牙白', Color(0xFFFAF9F4), Color(0xFF2A2622)),
      (PaperTone.night, '夜读', Color(0xFF171614), Color(0xFFCFC5B4)),
    ];
    final size = _size ?? p.fontSize;
    final height = _height ?? p.lineHeight;
    return [
      Text('纸张颜色',
          style: TextStyle(
              color: theme.ink, fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 12),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final tone in tones)
            Expanded(
              child: Padding(
                padding:
                    EdgeInsets.only(right: tone.$1 == PaperTone.night ? 0 : 10),
                child: _ToneCard(
                  label: tone.$2,
                  paper: tone.$3,
                  ink: tone.$4,
                  selected: p.tone == tone.$1,
                  outline: theme.line,
                  accent: theme.accent,
                  muted: theme.inkFaint,
                  onTap: () => _update(p.copyWith(tone: tone.$1)),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 24),
      Text('纸张质感',
          style: TextStyle(
              color: theme.ink, fontSize: 13, fontWeight: FontWeight.w600)),
      const SizedBox(height: 3),
      Text('只换纸纹，颜色仍由上面的纸张颜色决定 · 左右滑动查看更多',
          style: TextStyle(color: theme.inkFaint, fontSize: 11.5)),
      const SizedBox(height: 10),
      // 纸纹会继续增加（1.0 起 10+ 种）。横向滚动：无论多少种都只占一行高度，
      // 不挤压下面的字号/行距，也不会在 360 宽的小屏溢出。露出的半张卡片是
      // 可滑动的自然提示。保留 _TextureCard 的点击选择与选中态。
      Listener(
        onPointerSignal: _onTexturePointerSignal,
        child: SizedBox(
          height: 88,
          child: ListView.separated(
            key: const ValueKey('paper-texture-list'),
            controller: _textureScroll,
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.zero,
            itemCount: PaperTexture.values.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (context, index) {
              final texture = PaperTexture.values[index];
              return SizedBox(
                width: 96,
                child: _TextureCard(
                  key: ValueKey('paper-texture-${texture.name}'),
                  theme: theme,
                  texture: texture,
                  selected: p.texture == texture,
                  onTap: () => _update(p.copyWith(texture: texture)),
                ),
              );
            },
          ),
        ),
      ),
      const SizedBox(height: 24),
      _SliderBlock(
        title: '字号',
        valueText: '${size.round()}',
        theme: theme,
        child: Slider(
          value: size,
          min: 14,
          max: 26,
          divisions: 12,
          onChanged: (v) => setState(() => _size = v),
          onChangeEnd: (v) {
            _update(ref.read(readerPreferencesProvider).copyWith(fontSize: v));
            setState(() => _size = null);
          },
        ),
      ),
      const SizedBox(height: 14),
      _SliderBlock(
        title: '行距',
        valueText: height.toStringAsFixed(2),
        theme: theme,
        child: Slider(
          value: height,
          min: 1.3,
          max: 2.2,
          divisions: 18,
          onChanged: (v) => setState(() => _height = v),
          onChangeEnd: (v) {
            _update(
                ref.read(readerPreferencesProvider).copyWith(lineHeight: v));
            setState(() => _height = null);
          },
        ),
      ),
      const SizedBox(height: 8),
      Divider(height: 1, color: theme.line),
      _SwitchRow(
        theme: theme,
        title: '纸面光影',
        subtitle: '固定光源下的叶影与纸纹，关闭后纸面更平',
        value: p.lighting,
        onChanged: (v) => _update(p.copyWith(lighting: v)),
      ),
    ];
  }

  // ———————————————————— 翻页 ————————————————————

  List<Widget> _turning(BookTheme theme, ReaderPreferences p) => [
        if (widget.onHideChrome != null) ...[
          _ActionRow(
            theme: theme,
            icon: Icons.fullscreen,
            title: '沉浸阅读',
            subtitle: '收起工具栏，点击屏幕中央可恢复',
            onTap: () {
              widget.onHideChrome!();
              Navigator.pop(context);
            },
          ),
          Divider(height: 1, color: theme.line),
        ],
        _SwitchRow(
          theme: theme,
          title: '翻页动画',
          subtitle: '关闭后即时切换页面',
          value: p.motion,
          onChanged: (v) => _update(p.copyWith(motion: v)),
        ),
        Divider(height: 1, color: theme.line),
        _SwitchRow(
          key: const ValueKey('volume-keys-switch'),
          theme: theme,
          title: '音量键翻页',
          subtitle: '音量下下一页 / 音量上上一页',
          value: p.volumeKeys,
          onChanged: (v) => _update(p.copyWith(volumeKeys: v)),
        ),
        if (widget.onToggleOrientation != null) ...[
          Divider(height: 1, color: theme.line),
          _ActionRow(
            theme: theme,
            icon: Icons.screen_rotation,
            title: widget.landscapeLocked ? '恢复自动旋转' : '锁定横屏',
            subtitle: '横屏采用双页书籍布局',
            onTap: () {
              widget.onToggleOrientation!();
              Navigator.pop(context);
            },
          ),
        ],
      ];

  // ———————————————————— 声音触感 ————————————————————

  /// 音量卡片：纸面小卡片 + 0–100% 滑杆；拖动中的临时值由调用方维护。
  Widget _volumeCard({
    required BookTheme theme,
    required String title,
    required String subtitle,
    required String valueText,
    required Key sliderKey,
    required double value,
    required ValueChanged<double>? onChanged,
    required ValueChanged<double> onChangeEnd,
  }) =>
      Container(
        padding: const EdgeInsets.fromLTRB(14, 12, 10, 6),
        decoration: paperCard(theme),
        child: _SliderBlock(
          title: title,
          subtitle: subtitle,
          valueText: valueText,
          theme: theme,
          child: Slider(
            key: sliderKey,
            value: value,
            min: 0,
            max: 1,
            onChanged: onChanged,
            onChangeEnd: onChangeEnd,
          ),
        ),
      );

  List<Widget> _sound(BookTheme theme, ReaderPreferences p) {
    final volume = _volume ?? p.volume;
    final ambienceVolume = _ambienceVolume ?? p.ambienceVolume;
    // 「声音音量」只管翻页 / 取书 / 归架 / 合书；环境音有了自己的滑杆。
    final sfxEnabled = p.sound || p.shelfSound;
    return [
      _SwitchRow(
        theme: theme,
        title: '翻页声音',
        subtitle: '纸页摩擦声，随翻页动作触发',
        value: p.sound,
        onChanged: (v) => _update(p.copyWith(sound: v)),
      ),
      Divider(height: 1, color: theme.line),
      _SwitchRow(
        key: const ValueKey('shelf-sound-switch'),
        theme: theme,
        title: '取书 / 归架音效',
        subtitle: '从书架抽出、放回时的轻响',
        value: p.shelfSound,
        onChanged: (v) => _update(p.copyWith(shelfSound: v)),
      ),
      const SizedBox(height: 14),
      // 「声音音量」放在翻页 / 取书开关之后、环境音之前，用纸面卡片托起来；
      // 只管翻页 / 取书 / 归架 / 合书，拖动中立刻同步 AudioService。
      _volumeCard(
        theme: theme,
        title: '声音音量',
        subtitle: '翻页 / 取书 / 合书，统一调节',
        valueText: '${(volume * 100).round()}%',
        sliderKey: const ValueKey('sfx-volume-slider'),
        value: volume,
        onChanged: sfxEnabled
            ? (v) {
                setState(() => _volume = v);
                // 拖动中就让声音跟着变，不必等松手才生效。
                ref.read(audioServiceProvider).setVolume(v);
              }
            : null,
        onChangeEnd: (v) {
          _update(ref.read(readerPreferencesProvider).copyWith(volume: v));
          ref.read(audioServiceProvider).setVolume(v);
          setState(() => _volume = null);
        },
      ),
      const SizedBox(height: 16),
      Divider(height: 1, color: theme.line),
      _SwitchRow(
        key: const ValueKey('ambience-switch'),
        theme: theme,
        title: '环境音',
        subtitle: '内置场景给阅读配一段背景，也可以换成你本地的音频文件',
        value: p.ambience,
        onChanged: (v) => _update(p.copyWith(ambience: v)),
      ),
      const SizedBox(height: 8),
      _AmbienceSceneSection(
        theme: theme,
        selected: p.ambienceScene,
        enabled: p.ambience,
        busy: _ambienceBusy,
        hasCustom: _ambienceName != null,
        onSelect: _selectScene,
      ),
      const SizedBox(height: 10),
      _AmbienceSourceRow(
        theme: theme,
        name: _ambienceName,
        busy: _ambienceBusy,
        onPick: _pickAmbience,
        onReset: _resetAmbience,
      ),
      const SizedBox(height: 12),
      // 环境音自己的音量：与上面的「声音音量」互不影响；环境音关闭时置灰。
      _volumeCard(
        theme: theme,
        title: '环境音音量',
        subtitle: '内置场景 / 自定义音频，独立调节',
        valueText: '${(ambienceVolume * 100).round()}%',
        sliderKey: const ValueKey('ambience-volume-slider'),
        value: ambienceVolume,
        onChanged: p.ambience
            ? (v) {
                setState(() => _ambienceVolume = v);
                ref.read(audioServiceProvider).setAmbienceVolume(v);
              }
            : null,
        onChangeEnd: (v) {
          _update(
              ref.read(readerPreferencesProvider).copyWith(ambienceVolume: v));
          ref.read(audioServiceProvider).setAmbienceVolume(v);
          setState(() => _ambienceVolume = null);
        },
      ),
      const SizedBox(height: 10),
      Divider(height: 1, color: theme.line),
      _SwitchRow(
        theme: theme,
        title: '触觉反馈',
        subtitle: '翻页与取书时轻微振动；设备不支持时自动静默',
        value: p.haptic,
        onChanged: (v) => _update(p.copyWith(haptic: v)),
      ),
    ];
  }
}
