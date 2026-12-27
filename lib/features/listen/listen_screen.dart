import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../listen/listen_controller.dart';
import '../../listen/script.dart';
import '../../models/book_data.dart';
import '../../tts/speech_engine.dart';
import '../reader/reader_preferences.dart';
import 'listen_radio_painters.dart';
import 'listen_sheets.dart';

/// 听书页返回时告诉阅读页「听到哪了」，好把阅读页翻到同一段。
class ListenPosition {
  const ListenPosition(this.chapter, this.offset);
  final int chapter;
  final int offset;
}

const List<double> listenRateSteps = [0.75, 1.0, 1.25, 1.5, 1.75, 2.0];
const List<int> listenSleepSteps = [0, 15, 30, 45, 60];

String formatListenRate(double rate) {
  var s = rate.toStringAsFixed(2);
  if (s.endsWith('0')) s = s.substring(0, s.length - 1);
  if (s.endsWith('0')) s = s.substring(0, s.length - 1);
  if (s.endsWith('.')) s = s.substring(0, s.length - 1);
  return '$s×';
}

/// 听书模式：一台老式木质收音机 —— 刻度盘是全书进度，字幕窗跟随朗读滚动，
/// 旋钮调语速 / 定时，机底按键打开目录、声线台与逐句改人。
class ListenScreen extends ConsumerStatefulWidget {
  const ListenScreen({
    super.key,
    required this.book,
    required this.chapters,
    this.initialChapter = 0,
    this.initialOffset = 0,
    this.onPositionChanged,
    this.controller,
    this.autoPlay = false,
  });

  final BookData book;
  final List<ChapterData> chapters;
  final int initialChapter;
  final int initialOffset;

  /// 听到哪一句就通知一次（供上层把书架进度实时落盘）。
  final void Function(int chapter, int offset)? onPositionChanged;

  /// 测试可注入已配置的控制器；正常使用时由页面自己创建。
  final ListenController? controller;
  final bool autoPlay;

  @override
  ConsumerState<ListenScreen> createState() => _ListenScreenState();
}

class _ListenScreenState extends ConsumerState<ListenScreen> {
  late final ListenController _c;
  late final bool _ownsController;
  bool _backing = false;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _c = widget.controller ??
        ListenController(
          bookId: '${widget.book.id}',
          chapterTitles:
              widget.chapters.map((c) => c.title).toList(growable: false),
          chapterContents:
              widget.chapters.map((c) => c.content).toList(growable: false),
          engine: ref.read(speechEngineProvider),
          initialChapter: widget.initialChapter,
          initialOffset: widget.initialOffset,
          onPositionChanged: widget.onPositionChanged,
          autoPlay: widget.autoPlay,
        );
    _c.addListener(_onController);
    unawaited(_c.initialize());
  }

  void _onController() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_onController);
    if (_ownsController) _c.dispose();
    super.dispose();
  }

  Future<void> _goBack() async {
    if (_backing) return;
    _backing = true;
    final seg = _c.currentSegment;
    final chapter = _c.currentChapter;
    final offset = seg?.start ?? 0;
    await _c.pause();
    if (!mounted) return;
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop(ListenPosition(chapter, offset));
    } else {
      _backing = false;
    }
  }

  Future<void> _openSystemSettings() async {
    final ok = await _c.engine.openSystemSettings();
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF2B1B11),
          content: Text(
            '请在系统设置 → 语音合成（TTS）里安装并启用中文语音包，再回来点「重试」',
            style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 12),
          ),
        ),
      );
    }
  }

  Future<void> _openCastPicker(int index) async {
    if (index < 0 || index >= _c.lineCount) return;
    // 任意一句都能点：打开「特征匹配 + 这一句临时指定」面板，旁白句也能绑特征。
    await showListenLineMatchSheet(context, _c, index);
  }

  @override
  Widget build(BuildContext context) {
    final motion = ref.watch(readerPreferencesProvider.select((p) => p.motion)) &&
        !MediaQuery.disableAnimationsOf(context);
    return PopScope<ListenPosition>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_goBack());
      },
      child: Scaffold(
        backgroundColor: RadioPalette.room,
        body: Stack(children: [
          const Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(
                painter: RadioRoomPainter(lampOn: true),
              ),
            ),
          ),
          SafeArea(
            child: LayoutBuilder(builder: (context, constraints) {
              return SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: ConstrainedBox(
                  constraints:
                      BoxConstraints(minHeight: constraints.maxHeight),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 520),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(14, 6, 14, 12),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _TopBar(
                              title: widget.book.title,
                              onBack: _goBack,
                            ),
                            const SizedBox(height: 8),
                            _RadioCabinet(
                              controller: _c,
                              motion: motion,
                              onOpenSystemSettings: _openSystemSettings,
                              onOpenCastPicker: _openCastPicker,
                            ),
                            const SizedBox(height: 12),
                            _DockRow(
                              controller: _c,
                              onContents: () =>
                                  showListenContentsSheet(context, _c),
                              onVoices: () =>
                                  showListenVoiceSheet(context, _c),
                              onChangeSpeaker: () =>
                                  _openCastPicker(_c.cursor),
                            ),
                            const SizedBox(height: 10),
                            _Footer(controller: _c),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 顶栏 / 页脚
// ---------------------------------------------------------------------------

class _TopBar extends StatelessWidget {
  const _TopBar({required this.title, required this.onBack});
  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 44,
        child: Row(children: [
          _RoundGhostButton(
            key: const ValueKey('listen-back'),
            icon: Icons.arrow_back_rounded,
            tooltip: '返回阅读',
            onTap: onBack,
          ),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  '听 书 模 式',
                  style: TextStyle(
                    color: RadioPalette.brass.withValues(alpha: .82),
                    fontFamily: 'NotoSerifSC',
                    fontSize: 9.5,
                    letterSpacing: 3.4,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: RadioPalette.paper,
                    fontFamily: 'NotoSerifSC',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .6,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(
            width: 40,
            child: Icon(Icons.headphones_rounded,
                color: RadioPalette.brass, size: 19),
          ),
        ]),
      );
}

class _RoundGhostButton extends StatelessWidget {
  const _RoundGhostButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: tooltip,
        child: InkResponse(
          onTap: onTap,
          radius: 24,
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: RadioPalette.woodDark.withValues(alpha: .62),
              border: Border.all(
                  color: RadioPalette.brass.withValues(alpha: .28)),
            ),
            child: Icon(icon,
                color: RadioPalette.brass.withValues(alpha: .9), size: 19),
          ),
        ),
      );
}

class _Footer extends StatelessWidget {
  const _Footer({required this.controller});
  final ListenController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final error = c.playError;
    final note = error ?? c.notice;
    return Column(children: [
      if (note != null && note.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(
              error != null
                  ? Icons.error_outline_rounded
                  : Icons.info_outline_rounded,
              size: 13,
              color: (error != null
                      ? const Color(0xFFE8896E)
                      : RadioPalette.brass)
                  .withValues(alpha: .8),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                note,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: (error != null
                          ? const Color(0xFFE8896E)
                          : RadioPalette.paperDim)
                      .withValues(alpha: .72),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 10.5,
                  height: 1.4,
                ),
              ),
            ),
          ]),
        ),
      if (c.fallbackActive)
        Padding(
          padding: const EdgeInsets.only(bottom: 7),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Icon(Icons.cloud_off_rounded,
                size: 13,
                color: RadioPalette.lamp.withValues(alpha: .8)),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '云端声线连不上，已自动改用本机语音；稍后会自动重试云端',
                key: const ValueKey('listen-fallback-footer'),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: RadioPalette.lamp.withValues(alpha: .78),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 10.5,
                  height: 1.4,
                ),
              ),
            ),
          ]),
        ),
      Text(
        '纸书阅读器 · 慢慢听，别急着翻页',
        style: TextStyle(
          color: RadioPalette.paperDim.withValues(alpha: .32),
          fontFamily: 'NotoSerifSC',
          fontSize: 9.5,
          letterSpacing: 1.5,
        ),
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------
// 收音机木壳
// ---------------------------------------------------------------------------

class _RadioCabinet extends StatelessWidget {
  const _RadioCabinet({
    required this.controller,
    required this.motion,
    required this.onOpenSystemSettings,
    required this.onOpenCastPicker,
  });
  final ListenController controller;
  final bool motion;
  final VoidCallback onOpenSystemSettings;
  final ValueChanged<int> onOpenCastPicker;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    return Stack(children: [
      const Positioned.fill(
        child: RepaintBoundary(
          child: CustomPaint(painter: WoodCabinetPainter()),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          _BrandPlate(controller: c),
          const SizedBox(height: 10),
          _DialCluster(controller: c, motion: motion),
          const SizedBox(height: 10),
          _SubtitleWindow(
            controller: c,
            motion: motion,
            onOpenSystemSettings: onOpenSystemSettings,
            onOpenCastPicker: onOpenCastPicker,
          ),
          const SizedBox(height: 10),
          _GrilleRow(controller: c, motion: motion),
          const SizedBox(height: 12),
          _ControlsRow(controller: c, motion: motion),
        ]),
      ),
    ]);
  }
}

class _BrandPlate extends StatelessWidget {
  const _BrandPlate({required this.controller});
  final ListenController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final status = c.analyzing
        ? '解析中'
        : c.engineProblem
            ? '无语音'
            : c.playing
                ? (c.castActive ? '分角色播放' : '旁白朗读')
                : '待机';
    final active = c.playing || c.previewing;
    return Row(children: [
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          gradient: LinearGradient(colors: [
            RadioPalette.brass.withValues(alpha: .24),
            RadioPalette.brass.withValues(alpha: .08),
          ]),
          border: Border.all(color: RadioPalette.brass.withValues(alpha: .42)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.radio_rounded,
              size: 13, color: RadioPalette.lampHot.withValues(alpha: .92)),
          const SizedBox(width: 5),
          Text(
            '纸 书 电 台',
            style: TextStyle(
              color: RadioPalette.lampHot.withValues(alpha: .9),
              fontFamily: 'NotoSerifSC',
              fontSize: 9.5,
              letterSpacing: 1.6,
              fontWeight: FontWeight.w600,
            ),
          ),
        ]),
      ),
      const Spacer(),
      Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: c.engineProblem
              ? const Color(0xFFB4462F)
              : active
                  ? RadioPalette.lampHot
                  : RadioPalette.brass.withValues(alpha: .45),
          boxShadow: active
              ? [
                  BoxShadow(
                      color: RadioPalette.lamp.withValues(alpha: .8),
                      blurRadius: 6),
                ]
              : null,
        ),
      ),
      const SizedBox(width: 5),
      Text(
        status,
        style: TextStyle(
          color: RadioPalette.paperDim.withValues(alpha: .72),
          fontFamily: 'NotoSerifSC',
          fontSize: 10,
          letterSpacing: .6,
        ),
      ),
    ]);
  }
}

class _DialCluster extends StatelessWidget {
  const _DialCluster({required this.controller, required this.motion});
  final ListenController controller;
  final bool motion;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final title = c.currentChapterTitle;
    return Column(children: [
      SizedBox(
        height: 44,
        width: double.infinity,
        child: TweenAnimationBuilder<double>(
          tween: Tween<double>(end: c.bookProgress.clamp(0.0, 1.0)),
          duration:
              motion ? const Duration(milliseconds: 320) : Duration.zero,
          curve: Curves.easeOutCubic,
          builder: (context, value, _) => CustomPaint(
            key: const ValueKey('listen-dial'),
            painter: RadioDialPainter(progress: value, playing: c.playing),
          ),
        ),
      ),
      const SizedBox(height: 5),
      Row(children: [
        Icon(Icons.radio_button_checked_rounded,
            size: 11, color: RadioPalette.lamp.withValues(alpha: .65)),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            title.isEmpty ? '未命名章节' : '第 ${c.currentChapter + 1} 章 · $title',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: RadioPalette.paperDim.withValues(alpha: .68),
              fontFamily: 'NotoSerifSC',
              fontSize: 10.5,
              letterSpacing: .4,
            ),
          ),
        ),
        Text(
          c.lineCount == 0
              ? '— / —'
              : '${c.cursor + 1} / ${c.lineCount}',
          style: TextStyle(
            color: RadioPalette.paperDim.withValues(alpha: .55),
            fontFamily: 'NotoSerifSC',
            fontSize: 10,
            fontFeatures: const [FontFeature.tabularFigures()],
            letterSpacing: .5,
          ),
        ),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------------------
// 字幕窗
// ---------------------------------------------------------------------------

class _SubtitleWindow extends StatelessWidget {
  const _SubtitleWindow({
    required this.controller,
    required this.motion,
    required this.onOpenSystemSettings,
    required this.onOpenCastPicker,
  });
  final ListenController controller;
  final bool motion;
  final VoidCallback onOpenSystemSettings;
  final ValueChanged<int> onOpenCastPicker;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final Widget body;
    if (c.engineProblem) {
      body = _EngineProblemPanel(
        message: c.engineMessage,
        onRetry: () => c.retryEngine(),
        onSettings: onOpenSystemSettings,
      );
    } else if (c.analyzing) {
      body = const _WindowCentered(
        icon: Icons.auto_awesome_motion_rounded,
        text: '正在按你的特征规则分句…',
        detail: '点一句字幕就能给它设定符号特征和角色声线',
      );
    } else if (c.script == null || c.lineCount == 0) {
      body = _WindowCentered(
        icon: Icons.menu_book_rounded,
        text: c.playError ?? '这本书暂时没有可朗读的正文',
        detail: '回到阅读页看看正文内容',
      );
    } else {
      body = _SubtitleLines(
        controller: c,
        onTapLine: onOpenCastPicker,
      );
    }

    return Container(
      height: 138,
      width: double.infinity,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1E150D), Color(0xFF120C08)],
        ),
        border: Border.all(
            color: RadioPalette.brass.withValues(alpha: .22), width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .45),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
          BoxShadow(
            color: RadioPalette.lamp.withValues(alpha: .06),
            blurRadius: 14,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(11),
        child: Stack(children: [
          // 玻璃反光条
          Positioned(
            left: 0,
            top: 0,
            width: 90,
            height: 190,
            child: IgnorePointer(
              child: Transform.rotate(
                angle: -.38,
                alignment: Alignment.topLeft,
                child: Container(
                  color: Colors.white.withValues(alpha: .028),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 9, 14, 9),
            child: body,
          ),
        ]),
      ),
    );
  }
}

class _WindowCentered extends StatelessWidget {
  const _WindowCentered(
      {required this.icon, required this.text, this.detail});
  final IconData icon;
  final String text;
  final String? detail;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon,
                color: RadioPalette.lamp.withValues(alpha: .6), size: 22),
            const SizedBox(height: 7),
            Text(
              text,
              textAlign: TextAlign.center,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: RadioPalette.paper.withValues(alpha: .82),
                fontFamily: 'NotoSerifSC',
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
            if (detail != null)
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: Text(
                  detail!,
                  textAlign: TextAlign.center,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: RadioPalette.paperDim.withValues(alpha: .5),
                    fontFamily: 'NotoSerifSC',
                    fontSize: 10.5,
                  ),
                ),
              ),
          ],
        ),
      );
}

class _EngineProblemPanel extends StatelessWidget {
  const _EngineProblemPanel({
    required this.message,
    required this.onRetry,
    required this.onSettings,
  });
  final String message;
  final VoidCallback onRetry;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) => Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(Icons.volume_off_rounded,
                color: const Color(0xFFE8896E).withValues(alpha: .9),
                size: 18),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: RadioPalette.paper,
                  fontFamily: 'NotoSerifSC',
                  fontSize: 12,
                  height: 1.4,
                ),
              ),
            ),
          ]),
          const SizedBox(height: 10),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _MiniAction(
              key: const ValueKey('listen-tts-retry'),
              label: '重试',
              onTap: onRetry,
            ),
            const SizedBox(width: 8),
            _MiniAction(
              key: const ValueKey('listen-tts-settings'),
              label: '系统语音设置',
              onTap: onSettings,
            ),
          ]),
        ]),
      );
}

class _MiniAction extends StatelessWidget {
  const _MiniAction({super.key, required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            color: RadioPalette.brass.withValues(alpha: .12),
            border: Border.all(color: RadioPalette.brass.withValues(alpha: .5)),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: RadioPalette.lampHot,
              fontFamily: 'NotoSerifSC',
              fontSize: 11.5,
            ),
          ),
        ),
      );
}

class _SubtitleLines extends StatelessWidget {
  const _SubtitleLines({required this.controller, required this.onTapLine});
  final ListenController controller;
  final ValueChanged<int> onTapLine;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final cur = c.cursor;
    final hasPrev = cur > 0;
    final hasNext = cur + 1 < c.lineCount;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      if (hasPrev)
        _SideLine(
          key: const ValueKey('listen-subtitle-prev'),
          controller: c,
          index: cur - 1,
          onTap: () => unawaited(c.seekToLine(cur - 1)),
        )
      else
        const SizedBox(height: 19),
      const SizedBox(height: 3),
      Expanded(
        child: _CurrentLine(
          key: const ValueKey('listen-subtitle-current'),
          controller: c,
          index: cur,
          onTap: () => onTapLine(cur),
        ),
      ),
      const SizedBox(height: 2),
      if (hasNext)
        _SideLine(
          key: const ValueKey('listen-subtitle-next'),
          controller: c,
          index: cur + 1,
          onTap: () => unawaited(c.seekToLine(cur + 1)),
        )
      else
        const SizedBox(height: 19),
    ]);
  }
}

class _SpeakerLabel extends StatelessWidget {
  const _SpeakerLabel({
    required this.controller,
    required this.index,
    this.compact = false,
  });
  final ListenController controller;
  final int index;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final roleId = c.effectiveSpeaker(index);
    final color = listenRoleColor(c.script, roleId);
    final name = c.displayNameForRole(roleId);
    final overridden = c.isOverridden(index);
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: compact ? 5 : 6,
        height: compact ? 5 : 6,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: color,
          boxShadow: [
            BoxShadow(color: color.withValues(alpha: .65), blurRadius: 4),
          ],
        ),
      ),
      const SizedBox(width: 5),
      Flexible(
        child: Text(
          name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: color.withValues(alpha: .92),
            fontFamily: 'NotoSerifSC',
            fontSize: compact ? 10 : 10.5,
            fontWeight: FontWeight.w600,
            letterSpacing: .4,
          ),
        ),
      ),
      if (overridden)
        Padding(
          padding: const EdgeInsets.only(left: 5),
          child: Icon(Icons.edit_rounded,
              size: 10, color: RadioPalette.paperDim.withValues(alpha: .6)),
        ),
    ]);
  }
}

class _CurrentLine extends StatelessWidget {
  const _CurrentLine({
    super.key,
    required this.controller,
    required this.index,
    required this.onTap,
  });
  final ListenController controller;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final seg = c.lines[index];
    final color = listenRoleColor(c.script, c.effectiveSpeaker(index));
    final textColor = c.effectiveSpeaker(index) != narratorId
        ? RadioPalette.paper
        : const Color(0xFFD9C8A8);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Flexible(
            child: _SpeakerLabel(controller: c, index: index),
          ),
          const Spacer(),
          Icon(Icons.touch_app_rounded,
              size: 11,
              color: RadioPalette.paperDim.withValues(alpha: .32)),
        ]),
        const SizedBox(height: 3),
        Expanded(
          child: Text(
            seg.displayText,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: textColor,
              fontFamily: 'NotoSerifSC',
              fontSize: 15,
              height: 1.48,
              fontWeight: FontWeight.w500,
              letterSpacing: .2,
              shadows: [
                Shadow(
                  color: color.withValues(alpha: c.playing ? .35 : .12),
                  blurRadius: 10,
                ),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}

class _SideLine extends StatelessWidget {
  const _SideLine({
    super.key,
    required this.controller,
    required this.index,
    required this.onTap,
  });
  final ListenController controller;
  final int index;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final seg = c.lines[index];
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: SizedBox(
        height: 19,
        child: Opacity(
          opacity: .42,
          child: Row(children: [
            _SpeakerLabel(controller: c, index: index, compact: true),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                seg.displayText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: RadioPalette.paperDim,
                  fontFamily: 'NotoSerifSC',
                  fontSize: 11.5,
                  height: 1.3,
                ),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 喇叭网罩 + 猫眼
// ---------------------------------------------------------------------------

class _GrilleRow extends StatelessWidget {
  const _GrilleRow({required this.controller, required this.motion});
  final ListenController controller;
  final bool motion;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final active = c.playing && (c.speaking || c.previewing);
    final value = c.playing
        ? (c.speaking ? .22 + c.sentenceProgress * .62 : .16)
        : (c.previewing ? .5 : .04);
    return SizedBox(
      height: 32,
      child: Row(children: [
        Container(
          width: 48,
          height: 30,
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: const Color(0xFF0B0806),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
                color: RadioPalette.brass.withValues(alpha: .35)),
          ),
          child: CustomPaint(
            painter: MagicEyePainter(value: value, active: active),
          ),
        ),
        const SizedBox(width: 9),
        Expanded(
          child: CustomPaint(
            size: const Size(double.infinity, 30),
            painter: SpeakerClothPainter(playing: c.playing),
          ),
        ),
      ]),
    );
  }
}

// ---------------------------------------------------------------------------
// 旋钮 / 按键
// ---------------------------------------------------------------------------

class _ControlsRow extends StatelessWidget {
  const _ControlsRow({required this.controller, required this.motion});
  final ListenController controller;
  final bool motion;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final rateIdx = _nearestIndex(listenRateSteps, c.settings.rate);
    final sleepIdx = listenSleepSteps.indexOf(c.sleepMinutes).clamp(0, 4);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        _KnobControl(
          key: const ValueKey('listen-knob-rate'),
          label: '语 速',
          valueLabel: formatListenRate(listenRateSteps[rateIdx]),
          fraction: rateIdx / (listenRateSteps.length - 1),
          onTurn: (dir) {
            final next = (rateIdx + dir) % listenRateSteps.length;
            unawaited(c.setRate(
                listenRateSteps[(next + listenRateSteps.length) %
                    listenRateSteps.length]));
          },
        ),
        _TransportButton(
          key: const ValueKey('listen-prev'),
          icon: Icons.skip_previous_rounded,
          tooltip: '上一句',
          onTap: () => unawaited(c.previousSentence()),
        ),
        _PlayButton(controller: c, motion: motion),
        _TransportButton(
          key: const ValueKey('listen-next'),
          icon: Icons.skip_next_rounded,
          tooltip: '下一句',
          onTap: () => unawaited(c.nextSentence()),
        ),
        _KnobControl(
          key: const ValueKey('listen-knob-timer'),
          label: '定 时',
          valueLabel: listenSleepSteps[sleepIdx] == 0
              ? '关'
              : '${listenSleepSteps[sleepIdx]} 分',
          fraction: sleepIdx / (listenSleepSteps.length - 1),
          onTurn: (dir) {
            final next = (sleepIdx + dir) % listenSleepSteps.length;
            unawaited(c.setSleepMinutes(
                listenSleepSteps[(next + listenSleepSteps.length) %
                    listenSleepSteps.length]));
          },
        ),
      ],
    );
  }
}

int _nearestIndex(List<double> values, double v) {
  var best = 0;
  var bestDiff = double.infinity;
  for (var i = 0; i < values.length; i++) {
    final d = (values[i] - v).abs();
    if (d < bestDiff) {
      bestDiff = d;
      best = i;
    }
  }
  return best;
}

class _KnobControl extends StatefulWidget {
  const _KnobControl({
    super.key,
    required this.label,
    required this.valueLabel,
    required this.fraction,
    required this.onTurn,
  });
  final String label;
  final String valueLabel;
  final double fraction;
  final ValueChanged<int> onTurn;

  @override
  State<_KnobControl> createState() => _KnobControlState();
}

class _KnobControlState extends State<_KnobControl> {
  double _drag = 0;

  void _handleDelta(DragUpdateDetails d) {
    _drag += -d.delta.dy + d.delta.dx * .6;
    if (_drag > 16) {
      _drag = 0;
      widget.onTurn(1);
    } else if (_drag < -16) {
      _drag = 0;
      widget.onTurn(-1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final angle = knobAngleForFraction(widget.fraction);
    return Semantics(
      button: true,
      label: '${widget.label} ${widget.valueLabel}',
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => widget.onTurn(1),
        onVerticalDragUpdate: _handleDelta,
        onHorizontalDragUpdate: _handleDelta,
        onVerticalDragEnd: (_) => _drag = 0,
        onHorizontalDragEnd: (_) => _drag = 0,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            width: 52,
            height: 52,
            child: CustomPaint(painter: KnobPainter(angle: angle)),
          ),
          const SizedBox(height: 3),
          Text(
            widget.label,
            style: TextStyle(
              color: RadioPalette.brass.withValues(alpha: .82),
              fontFamily: 'NotoSerifSC',
              fontSize: 9,
              letterSpacing: 2,
            ),
          ),
          const SizedBox(height: 1),
          Text(
            widget.valueLabel,
            style: const TextStyle(
              color: RadioPalette.paper,
              fontFamily: 'NotoSerifSC',
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
          ),
        ]),
      ),
    );
  }
}

class _TransportButton extends StatelessWidget {
  const _TransportButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: tooltip,
        child: InkResponse(
          onTap: onTap,
          radius: 28,
          child: Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              gradient: const LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [Color(0xFF3A2518), Color(0xFF150D08)],
              ),
              border: Border.all(
                  color: RadioPalette.brass.withValues(alpha: .38), width: 1),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .5),
                  blurRadius: 5,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
            child: Icon(icon,
                color: RadioPalette.brass.withValues(alpha: .92), size: 21),
          ),
        ),
      );
}

class _PlayButton extends StatelessWidget {
  const _PlayButton({required this.controller, required this.motion});
  final ListenController controller;
  final bool motion;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final playing = c.playing;
    return Semantics(
      button: true,
      label: playing ? '暂停' : '播放',
      child: GestureDetector(
        key: const ValueKey('listen-play-toggle'),
        onTap: () => unawaited(c.togglePlay()),
        child: AnimatedContainer(
          duration: motion ? const Duration(milliseconds: 180) : Duration.zero,
          width: 58,
          height: 58,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: playing
                  ? const [Color(0xFFE6B872), Color(0xFF9B6E33)]
                  : const [Color(0xFFF0DFC0), Color(0xFFB99357)],
            ),
            border: Border.all(
                color: RadioPalette.lampHot.withValues(alpha: .55), width: 1.4),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .5),
                blurRadius: 7,
                offset: const Offset(0, 3),
              ),
              if (playing)
                BoxShadow(
                  color: RadioPalette.lamp.withValues(alpha: .45),
                  blurRadius: 14,
                ),
            ],
          ),
          child: Icon(
            playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
            color: const Color(0xFF2A180C),
            size: 32,
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------
// 机底按键
// ---------------------------------------------------------------------------

class _DockRow extends StatelessWidget {
  const _DockRow({
    required this.controller,
    required this.onContents,
    required this.onVoices,
    required this.onChangeSpeaker,
  });
  final ListenController controller;
  final VoidCallback onContents;
  final VoidCallback onVoices;
  final VoidCallback onChangeSpeaker;

  @override
  Widget build(BuildContext context) => Row(children: [
        Expanded(
          child: _DockKey(
            key: const ValueKey('listen-contents'),
            icon: Icons.list_rounded,
            label: '目录',
            onTap: onContents,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _DockKey(
            key: const ValueKey('listen-voice'),
            icon: Icons.tune_rounded,
            label: controller.castActive ? '声线 · 分角色' : '声线',
            onTap: onVoices,
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: _DockKey(
            key: const ValueKey('listen-change-speaker'),
            icon: Icons.record_voice_over_rounded,
            label: '点句匹配',
            onTap: onChangeSpeaker,
          ),
        ),
      ]);
}

class _DockKey extends StatelessWidget {
  const _DockKey({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(11),
        child: Container(
          height: 44,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
            gradient: const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Color(0xFF3E2819), Color(0xFF1E130C)],
            ),
            border: Border.all(
                color: RadioPalette.brass.withValues(alpha: .30), width: 1),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: .35),
                blurRadius: 5,
                offset: const Offset(0, 2),
              ),
            ],
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            Icon(icon,
                size: 16,
                color: RadioPalette.lampHot.withValues(alpha: .82)),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: RadioPalette.paper,
                  fontFamily: 'NotoSerifSC',
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  letterSpacing: .3,
                ),
              ),
            ),
          ]),
        ),
      );
}
