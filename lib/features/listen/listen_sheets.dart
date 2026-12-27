import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../listen/listen_controller.dart';
import '../../listen/listen_settings.dart';
import '../../listen/script.dart';
import '../../listen/script_builder.dart';
import '../../tts/speech_engine.dart';
import 'listen_radio_painters.dart';

const List<Color> _rolePalette = [
  Color(0xFFFFB45E),
  Color(0xFFE58C6B),
  Color(0xFF7FB7A4),
  Color(0xFFB99AE0),
  Color(0xFFE3C15B),
  Color(0xFF7FA8D9),
  Color(0xFFD989B0),
  Color(0xFF9BC56F),
  Color(0xFFE2A063),
  Color(0xFFB0B7C9),
];

/// 角色配色：旁白黄铜色，自建角色按顺序取色。
Color listenRoleColor(ScriptBook? script, String roleId) {
  if (roleId == narratorId) return RadioPalette.brass;
  final order = script?.roleById(roleId)?.order ??
      (roleId.hashCode.abs() % _rolePalette.length);
  return _rolePalette[order % _rolePalette.length];
}

/// 深色木纹浮层外壳（声线 / 目录 / 特征匹配共用）。
class RadioSheetShell extends StatelessWidget {
  const RadioSheetShell({
    super.key,
    required this.title,
    this.subtitle,
    required this.child,
    required this.onClose,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        border:
            Border.all(color: RadioPalette.brass.withValues(alpha: .26), width: 1),
        gradient: const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF352115), Color(0xFF1B110B)],
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .55),
            blurRadius: 24,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.only(top: 10, bottom: 4),
          child: Container(
            width: 38,
            height: 4,
            decoration: BoxDecoration(
              color: RadioPalette.brass.withValues(alpha: .5),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 8, 8),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: RadioPalette.paper,
                      fontFamily: 'NotoSerifSC',
                      fontSize: 20,
                      fontWeight: FontWeight.w600,
                      letterSpacing: 1.2,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(
                        subtitle!,
                        style: TextStyle(
                          color: RadioPalette.paperDim.withValues(alpha: .72),
                          fontFamily: 'NotoSerifSC',
                          fontSize: 11.5,
                          height: 1.4,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            IconButton(
              tooltip: '关闭',
              key: const ValueKey('listen-sheet-close'),
              onPressed: onClose,
              icon: Icon(Icons.close_rounded,
                  color: RadioPalette.brass.withValues(alpha: .85), size: 22),
            ),
          ]),
        ),
        Container(height: 1, color: RadioPalette.brass.withValues(alpha: .14)),
        Expanded(child: child),
      ]),
    );
  }
}

double _sheetHeight(BuildContext context, double factor) =>
    MediaQuery.sizeOf(context).height * factor;

InputDecoration _fieldDeco(String label, {String? hint}) => InputDecoration(
      labelText: label,
      hintText: hint,
      labelStyle: TextStyle(
          color: RadioPalette.paperDim.withValues(alpha: .78),
          fontFamily: 'NotoSerifSC',
          fontSize: 11.5),
      hintStyle: TextStyle(
          color: RadioPalette.paperDim.withValues(alpha: .42),
          fontFamily: 'NotoSerifSC',
          fontSize: 11),
      filled: true,
      fillColor: RadioPalette.woodDark.withValues(alpha: .75),
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: BorderSide(color: RadioPalette.brass.withValues(alpha: .25)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: BorderSide(color: RadioPalette.brass.withValues(alpha: .25)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(9),
        borderSide: BorderSide(
            color: RadioPalette.lamp.withValues(alpha: .8), width: 1.2),
      ),
    );

const TextStyle _fieldTextStyle = TextStyle(
    color: RadioPalette.paper, fontFamily: 'NotoSerifSC', fontSize: 13);

ButtonStyle _warmFilledStyle([Color? bg]) => ElevatedButton.styleFrom(
      backgroundColor: bg ?? RadioPalette.lamp.withValues(alpha: .28),
      foregroundColor: RadioPalette.lampHot,
      disabledBackgroundColor: RadioPalette.lamp.withValues(alpha: .08),
      disabledForegroundColor: RadioPalette.paperDim,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: RadioPalette.lamp.withValues(alpha: .55)),
      ),
    );

// ===========================================================================
// 声线台
// ===========================================================================

Future<void> showListenVoiceSheet(
    BuildContext context, ListenController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: .62),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SizedBox(
        height: _sheetHeight(ctx, .86),
        child: RadioSheetShell(
          title: '声线台',
          subtitle: '自己建角色、挑预设音色，再用符号特征告诉系统哪句话是谁说的',
          onClose: () => Navigator.of(ctx).pop(),
          child: _VoiceSheetBody(
              controller: controller, key: const ValueKey('listen-voice-sheet')),
        ),
      ),
    ),
  );
}

class _VoiceSheetBody extends StatefulWidget {
  const _VoiceSheetBody({super.key, required this.controller});
  final ListenController controller;

  @override
  State<_VoiceSheetBody> createState() => _VoiceSheetBodyState();
}

class _VoiceSheetBodyState extends State<_VoiceSheetBody> {
  final Set<String> _expanded = {narratorId};

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final script = c.script;
        final roles = c.settings.roles;
        final snapshot = c.snapshot;
        final source = c.effectiveVoiceSource;
        final voices = source == VoiceSource.cloud
            ? (snapshot?.cloudVoices ?? const <TtsVoice>[])
            : (snapshot?.systemVoices ?? const <TtsVoice>[]);
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(14, 10, 6, 10),
              decoration: _boxDeco(),
              child: Row(children: [
                Icon(Icons.graphic_eq_rounded,
                    color: RadioPalette.lamp.withValues(alpha: .9), size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('按特征分角色朗读',
                          style: TextStyle(
                              color: RadioPalette.paper,
                              fontFamily: 'NotoSerifSC',
                              fontSize: 14.5,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 2),
                      Text(
                        c.settings.rules.isEmpty
                            ? '还没建特征规则，现在全部由旁白读；去下面「特征规则」加一条试试'
                            : '命中特征规则的句子交给对应角色；关掉后除手动指定外全用旁白',
                        style: TextStyle(
                            color: RadioPalette.paperDim.withValues(alpha: .65),
                            fontFamily: 'NotoSerifSC',
                            fontSize: 10.5,
                            height: 1.35),
                      ),
                    ],
                  ),
                ),
                Switch(
                  key: const ValueKey('listen-cast-switch'),
                  value: c.settings.castEnabled,
                  onChanged: (v) => c.setCastEnabled(v),
                  activeTrackColor: RadioPalette.lamp.withValues(alpha: .55),
                  activeThumbColor: RadioPalette.lampHot,
                  inactiveTrackColor: RadioPalette.woodLight.withValues(alpha: .35),
                  inactiveThumbColor: RadioPalette.paperDim.withValues(alpha: .7),
                ),
              ]),
            ),
            const SizedBox(height: 10),
            _SourceCard(controller: c),
            const SizedBox(height: 10),
            if (snapshot != null && !snapshot.ready)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  c.engineMessage,
                  style: TextStyle(
                      color: RadioPalette.ribbon.withValues(alpha: .85),
                      fontFamily: 'NotoSerifSC',
                      fontSize: 11.5),
                ),
              ),
            _RulesEntryCard(
              controller: c,
              onManage: () => showListenRulesSheet(context, c),
            ),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: Text('角色与声线（${roles.length}）',
                    style: const TextStyle(
                        color: RadioPalette.paper,
                        fontFamily: 'NotoSerifSC',
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600)),
              ),
              OutlinedButton.icon(
                key: const ValueKey('listen-add-role'),
                onPressed: () async {
                  final created = await _showAddRoleDialog(context, c);
                  if (created != null) {
                    setState(() => _expanded.add(created.id));
                  }
                },
                icon: const Icon(Icons.add_rounded, size: 16),
                label: const Text('新建角色',
                    style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  foregroundColor: RadioPalette.lampHot,
                  side: BorderSide(color: RadioPalette.brass.withValues(alpha: .45)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  minimumSize: const Size(0, 32),
                ),
              ),
            ]),
            const SizedBox(height: 8),
            for (final role in roles)
              _RoleVoiceCard(
                key: ValueKey('listen-role-${role.id}'),
                controller: c,
                script: script,
                role: role,
                voices: voices,
                source: source,
                expanded: _expanded.contains(role.id),
                onToggle: () => setState(() {
                  if (!_expanded.remove(role.id)) _expanded.add(role.id);
                }),
                onDelete: () => _confirmDeleteRole(context, c, role),
              ),
            const SizedBox(height: 6),
            Center(
              child: TextButton.icon(
                key: const ValueKey('listen-roles-reset-all'),
                onPressed: () => c.resetRoleVoices(),
                icon: Icon(Icons.restart_alt_rounded,
                    size: 17, color: RadioPalette.brass.withValues(alpha: .85)),
                label: Text('全部恢复默认声线',
                    style: TextStyle(
                        color: RadioPalette.brass.withValues(alpha: .9),
                        fontFamily: 'NotoSerifSC',
                        fontSize: 12.5)),
              ),
            ),
          ],
        );
      },
    );
  }
}

BoxDecoration _boxDeco({bool active = false}) => BoxDecoration(
      color: RadioPalette.woodDeep.withValues(alpha: active ? .75 : .55),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(
          color: active
              ? RadioPalette.lamp.withValues(alpha: .4)
              : RadioPalette.brass.withValues(alpha: .18)),
    );

class _SourceCard extends StatelessWidget {
  const _SourceCard({required this.controller});
  final ListenController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final cloudAvailable = c.cloudAvailable;
    final systemAvailable =
        (c.snapshot?.systemVoices.isNotEmpty ?? false);
    final source = c.effectiveVoiceSource;
    final String hint;
    if (!cloudAvailable) {
      hint = '当前设备没有可用的云端声线，先用本机语音；手机版联网时默认云端神经音色';
    } else if (source == VoiceSource.cloud) {
      hint = systemAvailable
          ? '联网朗读时会把当前句子发给微软神经语音服务合成；连不上自动改用本机语音，稍后自动重试'
          : '联网朗读时会把当前句子发给微软神经语音服务合成；当前设备没有本机系统语音，需保持联网';
    } else {
      hint = '使用本机系统 TTS 朗读，离线可用；多句连续朗读由系统语音队列自动衔接';
    }
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: _boxDeco(),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(
            source == VoiceSource.cloud
                ? Icons.cloud_outlined
                : Icons.smartphone_rounded,
            color: RadioPalette.lamp.withValues(alpha: .9),
            size: 17,
          ),
          const SizedBox(width: 8),
          const Text('声线来源',
              style: TextStyle(
                  color: RadioPalette.paper,
                  fontFamily: 'NotoSerifSC',
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600)),
          const Spacer(),
          if (c.fallbackActive)
            Text('已临时用本机',
                style: TextStyle(
                    color: RadioPalette.ribbon.withValues(alpha: .9),
                    fontFamily: 'NotoSerifSC',
                    fontSize: 10)),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: _SourceOption(
              key: const ValueKey('listen-source-cloud'),
              label: '云端神经声线',
              tag: cloudAvailable ? '多音色 · 需联网' : '当前不可用',
              icon: Icons.graphic_eq_rounded,
              selected: source == VoiceSource.cloud,
              enabled: cloudAvailable,
              onTap: () => c.setVoiceSource(VoiceSource.cloud),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _SourceOption(
              key: const ValueKey('listen-source-system'),
              label: '本机系统语音',
              tag: systemAvailable ? '离线可用' : '当前不可用',
              icon: Icons.smartphone_rounded,
              selected: source == VoiceSource.system,
              enabled: systemAvailable,
              onTap: () => c.setVoiceSource(VoiceSource.system),
            ),
          ),
        ]),
        const SizedBox(height: 7),
        Text(
          hint,
          style: TextStyle(
              color: RadioPalette.paperDim.withValues(alpha: .62),
              fontFamily: 'NotoSerifSC',
              fontSize: 10,
              height: 1.4),
        ),
        if (c.fallbackActive) ...[
          const SizedBox(height: 6),
          Text(
            '刚才云端连接失败，这一句已自动换成本机语音读；稍后会自动重试云端。',
            key: const ValueKey('listen-fallback-note'),
            style: TextStyle(
                color: RadioPalette.ribbon.withValues(alpha: .88),
                fontFamily: 'NotoSerifSC',
                fontSize: 10.5,
                height: 1.4),
          ),
        ],
      ]),
    );
  }
}

class _SourceOption extends StatelessWidget {
  const _SourceOption({
    super.key,
    required this.label,
    required this.tag,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final String label;
  final String tag;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final active = selected && enabled;
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 7),
          decoration: BoxDecoration(
            color: active
                ? RadioPalette.lamp.withValues(alpha: .16)
                : RadioPalette.woodDark.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: active
                  ? RadioPalette.lamp.withValues(alpha: .75)
                  : RadioPalette.brass.withValues(alpha: .18),
              width: active ? 1.1 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Icon(icon,
                    size: 14,
                    color: active
                        ? RadioPalette.lampHot
                        : RadioPalette.paperDim.withValues(alpha: .78)),
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active
                          ? RadioPalette.paper
                          : RadioPalette.paperDim.withValues(alpha: .85),
                      fontFamily: 'NotoSerifSC',
                      fontSize: 12,
                      fontWeight: active ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
              ]),
              const SizedBox(height: 2),
              Text(
                tag,
                style: TextStyle(
                  color: active
                      ? RadioPalette.lampHot.withValues(alpha: .85)
                      : RadioPalette.paperDim.withValues(alpha: .5),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 9.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RulesEntryCard extends StatelessWidget {
  const _RulesEntryCard({required this.controller, required this.onManage});
  final ListenController controller;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final rules = c.settings.rules;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: _boxDeco(active: rules.isNotEmpty),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(Icons.manage_search_rounded,
              color: RadioPalette.lamp.withValues(alpha: .9), size: 18),
          const SizedBox(width: 8),
          const Expanded(
            child: Text('特征规则（决定谁说话）',
                style: TextStyle(
                    color: RadioPalette.paper,
                    fontFamily: 'NotoSerifSC',
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600)),
          ),
          Text('${rules.length} 条',
              style: TextStyle(
                  color: RadioPalette.paperDim.withValues(alpha: .7),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 11)),
        ]),
        const SizedBox(height: 6),
        Text(
          rules.isEmpty
              ? '例如：让「（ ）」包住的句子用角色「心声」读，或者让「系统：」开头的句子用「系统播报」读。也可以在播放器里直接点一句话快速建。'
              : '例：${rules.take(3).map((r) => r.isPrefix ? '「${r.left}」开头' : '「${r.left}…${r.right}」').join('、')}${rules.length > 3 ? ' 等' : ''}。嵌套括号内层优先，同层上面规则优先。',
          style: TextStyle(
              color: RadioPalette.paperDim.withValues(alpha: .65),
              fontFamily: 'NotoSerifSC',
              fontSize: 10.5,
              height: 1.45),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: OutlinedButton.icon(
              key: const ValueKey('listen-open-rules'),
              onPressed: onManage,
              icon: const Icon(Icons.rule_rounded, size: 16),
              label: Text(rules.isEmpty ? '添加 / 管理特征规则' : '管理特征规则',
                  style: const TextStyle(
                      fontFamily: 'NotoSerifSC', fontSize: 12)),
              style: OutlinedButton.styleFrom(
                foregroundColor: RadioPalette.lampHot,
                side: BorderSide(color: RadioPalette.brass.withValues(alpha: .4)),
              ),
            ),
          ),
        ]),
      ]),
    );
  }
}

// ===========================================================================
// 角色卡片与新建 / 改名 / 删除
// ===========================================================================

class _RoleVoiceCard extends StatelessWidget {
  const _RoleVoiceCard({
    super.key,
    required this.controller,
    required this.script,
    required this.role,
    required this.voices,
    required this.source,
    required this.expanded,
    required this.onToggle,
    required this.onDelete,
  });

  final ListenController controller;
  final ScriptBook? script;
  final ListenRole role;
  final List<TtsVoice> voices;
  final VoiceSource source;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final roleId = role.id;
    final cloud = source == VoiceSource.cloud;
    final rv = c.roleVoice(roleId);
    final color = listenRoleColor(script, roleId);
    final name = role.name;
    final preset = voicePresetById(rv.presetId);
    final selectedVoiceId = cloud ? rv.cloudVoiceId : rv.voiceId;
    final voice = voices.where((v) => v.id == selectedVoiceId).toList();
    final voiceLabel = selectedVoiceId.isEmpty
        ? (cloud ? '自动选云端音色' : '自动选系统语音')
        : (voice.isEmpty
            ? (cloud ? '云端音色' : '系统语音')
            : voice.first.name);
    final isPreviewing = c.previewingRoleId == roleId;
    final speakingThis =
        c.playing && c.speaking && c.effectiveSpeaker(c.cursor) == roleId;

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: RadioPalette.woodDeep.withValues(alpha: speakingThis ? .78 : .46),
        borderRadius: BorderRadius.circular(13),
        border: Border.all(
          color: speakingThis
              ? color.withValues(alpha: .55)
              : RadioPalette.brass.withValues(alpha: .12),
        ),
      ),
      child: Column(children: [
        InkWell(
          borderRadius: BorderRadius.circular(13),
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 9, 4, 9),
            child: Row(children: [
              _RoleDot(color: color, active: speakingThis || isPreviewing),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Flexible(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: RadioPalette.paper,
                            fontFamily: 'NotoSerifSC',
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (roleId == narratorId)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text('固定角色',
                              style: TextStyle(
                                  color: color.withValues(alpha: .75),
                                  fontFamily: 'NotoSerifSC',
                                  fontSize: 10)),
                        ),
                      if (speakingThis)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Text('正在读',
                              style: TextStyle(
                                  color: color.withValues(alpha: .9),
                                  fontFamily: 'NotoSerifSC',
                                  fontSize: 10)),
                        ),
                    ]),
                    const SizedBox(height: 2),
                    Text(
                      expanded
                          ? '${preset.name} · $voiceLabel'
                          : '${preset.name} · ${rv.pitch.toStringAsFixed(2)} 音高 · ${rv.rate.toStringAsFixed(2)} 语速',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: RadioPalette.paperDim.withValues(alpha: .62),
                        fontFamily: 'NotoSerifSC',
                        fontSize: 10.5,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '改名',
                key: ValueKey('listen-role-rename-$roleId'),
                onPressed: () => _showRenameRoleDialog(context, c, role),
                icon: Icon(Icons.edit_outlined,
                    size: 16, color: RadioPalette.paperDim.withValues(alpha: .8)),
                visualDensity: VisualDensity.compact,
              ),
              if (roleId != narratorId)
                IconButton(
                  tooltip: '删除角色',
                  key: ValueKey('listen-role-delete-$roleId'),
                  onPressed: onDelete,
                  icon: Icon(Icons.delete_outline_rounded,
                      size: 16,
                      color: RadioPalette.ribbon.withValues(alpha: .8)),
                  visualDensity: VisualDensity.compact,
                ),
              Icon(
                expanded
                    ? Icons.keyboard_arrow_up_rounded
                    : Icons.keyboard_arrow_down_rounded,
                color: RadioPalette.brass.withValues(alpha: .65),
                size: 20,
              ),
              const SizedBox(width: 4),
            ]),
          ),
        ),
        if (expanded)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in voicePresets)
                    _PresetPill(
                      key: ValueKey('listen-preset-$roleId-${p.id}'),
                      label: p.name,
                      selected: rv.presetId == p.id,
                      color: color,
                      onTap: () => c.setRoleVoice(roleId, voiceFromPreset(p.id)),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              if (voices.isNotEmpty)
                Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: RadioPalette.woodDark.withValues(alpha: .7),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: RadioPalette.brass.withValues(alpha: .2)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      key: ValueKey('listen-voice-pick-$roleId'),
                      isExpanded: true,
                      dropdownColor: const Color(0xFF2A1B12),
                      icon: Icon(Icons.expand_more_rounded,
                          color: RadioPalette.brass.withValues(alpha: .8),
                          size: 18),
                      style: const TextStyle(
                          color: RadioPalette.paper,
                          fontFamily: 'NotoSerifSC',
                          fontSize: 12),
                      value: voices.any((v) => v.id == selectedVoiceId)
                          ? selectedVoiceId
                          : '',
                      items: [
                        DropdownMenuItem<String>(
                          value: '',
                          child: Text(
                              cloud ? '自动选云端音色' : '自动选系统语音',
                              style: const TextStyle(
                                  fontFamily: 'NotoSerifSC', fontSize: 12)),
                        ),
                        for (final v in voices)
                          DropdownMenuItem<String>(
                            value: v.id,
                            child: Text(
                              '${v.name} · ${v.locale}${v.networkRequired && !cloud ? ' · 在线' : ''}',
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontFamily: 'NotoSerifSC', fontSize: 12),
                            ),
                          ),
                      ],
                      onChanged: (v) => c.setRoleVoice(
                        roleId,
                        rv.copyWith(
                            presetId: 'custom',
                            cloudVoiceId: cloud ? (v ?? '') : rv.cloudVoiceId,
                            voiceId: cloud ? rv.voiceId : (v ?? '')),
                      ),
                    ),
                  ),
                )
              else
                Text(
                    cloud
                        ? '没有检测到云端中文音色，将使用默认云端声线'
                        : '系统未列出可选语音，将使用默认中文语音；可在上面调节音高与语速',
                    style: TextStyle(
                        color: RadioPalette.paperDim.withValues(alpha: .55),
                        fontFamily: 'NotoSerifSC',
                        fontSize: 10.5)),
              const SizedBox(height: 4),
              _LabeledSlider(
                sliderKey: ValueKey('listen-pitch-$roleId'),
                label: '音高',
                valueText: rv.pitch.toStringAsFixed(2),
                value: rv.pitch,
                onChanged: (v) => c.setRoleVoice(
                    roleId, rv.copyWith(presetId: 'custom', pitch: v)),
              ),
              _LabeledSlider(
                sliderKey: ValueKey('listen-rate-$roleId'),
                label: '语速',
                valueText: rv.rate.toStringAsFixed(2),
                value: rv.rate,
                onChanged: (v) => c.setRoleVoice(
                    roleId, rv.copyWith(presetId: 'custom', rate: v)),
              ),
              const SizedBox(height: 4),
              Row(children: [
                Expanded(
                  child: SizedBox(
                    height: 34,
                    child: OutlinedButton.icon(
                      key: ValueKey('listen-preview-$roleId'),
                      onPressed: () => c.previewRole(roleId),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: color,
                        side: BorderSide(color: color.withValues(alpha: .55)),
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(9)),
                      ),
                      icon: Icon(
                          isPreviewing
                              ? Icons.graphic_eq_rounded
                              : Icons.play_arrow_rounded,
                          size: 16),
                      label: Text(isPreviewing ? '试听中…' : '试听这个声线',
                          style: const TextStyle(
                              fontFamily: 'NotoSerifSC', fontSize: 11.5)),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  height: 34,
                  child: TextButton(
                    key: ValueKey('listen-role-reset-$roleId'),
                    onPressed: () => c.resetRoleVoice(roleId),
                    style: TextButton.styleFrom(
                      foregroundColor: RadioPalette.brass.withValues(alpha: .85),
                      padding:
                          const EdgeInsets.symmetric(horizontal: 10),
                    ),
                    child: const Text('默认',
                        style: TextStyle(
                            fontFamily: 'NotoSerifSC', fontSize: 11.5)),
                  ),
                ),
              ]),
            ]),
          ),
      ]),
    );
  }
}

Future<ListenRole?> _showAddRoleDialog(
    BuildContext context, ListenController c) async {
  String name = '';
  String presetId = 'neutral';
  final presets = voicePresets.where((p) => p.id != 'custom').toList();
  final result = await showDialog<ListenRole>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setD) => AlertDialog(
        backgroundColor: const Color(0xFF2A1A10),
        title: const Text('新建角色',
            style: TextStyle(
                color: RadioPalette.paper,
                fontFamily: 'NotoSerifSC',
                fontSize: 17)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('listen-new-role-name'),
                autofocus: true,
                style: _fieldTextStyle,
                decoration: _fieldDeco('角色名字', hint: '例如：系统、男主、内心独白'),
                onChanged: (v) => name = v,
              ),
              const SizedBox(height: 12),
              Text('选一个预设声线档位（建好后还能微调）',
                  style: TextStyle(
                      color: RadioPalette.paperDim.withValues(alpha: .75),
                      fontFamily: 'NotoSerifSC',
                      fontSize: 11)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final p in presets)
                    _PresetPill(
                      key: ValueKey('listen-new-role-preset-${p.id}'),
                      label: p.name,
                      selected: presetId == p.id,
                      color: RadioPalette.lamp,
                      onTap: () => setD(() => presetId = p.id),
                    ),
                ],
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('取消',
                style: TextStyle(
                    color: RadioPalette.paperDim, fontFamily: 'NotoSerifSC')),
          ),
          ElevatedButton(
            key: const ValueKey('listen-new-role-confirm'),
            style: _warmFilledStyle(),
            onPressed: () async {
              final role = await c.addRole(name, presetId: presetId);
              if (ctx.mounted) Navigator.of(ctx).pop(role);
            },
            child: const Text('创建',
                style: TextStyle(fontFamily: 'NotoSerifSC')),
          ),
        ],
      ),
    ),
  );
  return result;
}

Future<void> _showRenameRoleDialog(
    BuildContext context, ListenController c, ListenRole role) {
  return showDialog<void>(
    context: context,
    builder: (ctx) => _RenameRoleDialog(controller: c, role: role),
  );
}

/// 独立 StatefulWidget 管理输入控制器，等弹窗退场动画结束卸载时再 dispose，
/// 避免 `await showDialog` 一返回就 dispose 导致退场帧 TextField 读到已释放控制器。
class _RenameRoleDialog extends StatefulWidget {
  const _RenameRoleDialog({required this.controller, required this.role});
  final ListenController controller;
  final ListenRole role;

  @override
  State<_RenameRoleDialog> createState() => _RenameRoleDialogState();
}

class _RenameRoleDialogState extends State<_RenameRoleDialog> {
  late final TextEditingController _ctrl =
      TextEditingController(text: widget.role.name);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final role = widget.role;
    return AlertDialog(
      backgroundColor: const Color(0xFF2A1A10),
      title: Text('重命名「${role.name}」',
          style: const TextStyle(
              color: RadioPalette.paper,
              fontFamily: 'NotoSerifSC',
              fontSize: 16)),
      content: TextField(
        key: const ValueKey('listen-rename-input'),
        controller: _ctrl,
        autofocus: true,
        style: _fieldTextStyle,
        decoration: _fieldDeco('新名字'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消',
              style: TextStyle(
                  color: RadioPalette.paperDim, fontFamily: 'NotoSerifSC')),
        ),
        ElevatedButton(
          key: const ValueKey('listen-rename-confirm'),
          style: _warmFilledStyle(),
          onPressed: () async {
            final navigator = Navigator.of(context);
            await c.renameRole(role.id, _ctrl.text);
            navigator.pop();
          },
          child: const Text('保存', style: TextStyle(fontFamily: 'NotoSerifSC')),
        ),
      ],
    );
  }
}

Future<void> _confirmDeleteRole(
    BuildContext context, ListenController c, ListenRole role) async {
  final ruleCount = c.settings.rules.where((r) => r.roleId == role.id).length;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF2A1A10),
      title: Text('删除角色「${role.name}」？',
          style: const TextStyle(
              color: RadioPalette.paper,
              fontFamily: 'NotoSerifSC',
              fontSize: 16)),
      content: Text(
        ruleCount > 0
            ? '绑在它身上的 $ruleCount 条特征规则和指向它的单句指定都会一起删掉，那些句子会回到其它特征规则或旁白。'
            : '指向这个角色的单句指定会一起清掉，相关句子回到旁白。',
        style: const TextStyle(
            color: RadioPalette.paperDim, fontFamily: 'NotoSerifSC', fontSize: 12.5),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(false),
          child: const Text('取消',
              style: TextStyle(
                  color: RadioPalette.paperDim, fontFamily: 'NotoSerifSC')),
        ),
        TextButton(
          key: const ValueKey('listen-delete-role-confirm'),
          onPressed: () => Navigator.of(ctx).pop(true),
          child: Text('删除',
              style: TextStyle(
                  color: RadioPalette.ribbon.withValues(alpha: .95),
                  fontFamily: 'NotoSerifSC')),
        ),
      ],
    ),
  );
  if (ok == true) await c.deleteRole(role.id);
}

class _RoleDot extends StatelessWidget {
  const _RoleDot({required this.color, this.active = false});
  final Color color;
  final bool active;

  @override
  Widget build(BuildContext context) => Container(
        width: 14,
        height: 14,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: active ? color.withValues(alpha: .18) : Colors.transparent,
        ),
        child: Container(
          width: 9,
          height: 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: color,
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: active ? .65 : .25),
                blurRadius: active ? 7 : 3,
              ),
            ],
          ),
        ),
      );
}

class _PresetPill extends StatelessWidget {
  const _PresetPill({
    super.key,
    required this.label,
    required this.selected,
    required this.color,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
          decoration: BoxDecoration(
            color: selected
                ? color.withValues(alpha: .20)
                : RadioPalette.woodDark.withValues(alpha: .55),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: selected
                    ? color.withValues(alpha: .8)
                    : RadioPalette.brass.withValues(alpha: .16)),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected
                  ? RadioPalette.lampHot
                  : RadioPalette.paperDim.withValues(alpha: .78),
              fontFamily: 'NotoSerifSC',
              fontSize: 11,
            ),
          ),
        ),
      );
}

class _LabeledSlider extends StatelessWidget {
  const _LabeledSlider({
    required this.sliderKey,
    required this.label,
    required this.valueText,
    required this.value,
    required this.onChanged,
  });
  final Key sliderKey;
  final String label;
  final String valueText;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(children: [
        SizedBox(
          width: 30,
          child: Text(label,
              style: TextStyle(
                  color: RadioPalette.paperDim.withValues(alpha: .75),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 11)),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
              activeTrackColor: RadioPalette.lamp,
              inactiveTrackColor: RadioPalette.woodLight.withValues(alpha: .35),
              thumbColor: RadioPalette.lampHot,
              overlayColor: RadioPalette.lamp.withValues(alpha: .16),
            ),
            child: Slider(
              key: sliderKey,
              value: value.clamp(0.5, 2.0),
              min: .5,
              max: 2.0,
              divisions: 30,
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 34,
          child: Text(valueText,
              textAlign: TextAlign.right,
              style: TextStyle(
                  color: RadioPalette.paperDim.withValues(alpha: .8),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 10.5)),
        ),
      ]);
}

// ===========================================================================
// 特征规则管理浮层
// ===========================================================================

Future<void> showListenRulesSheet(
    BuildContext context, ListenController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: .62),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SizedBox(
        height: _sheetHeight(ctx, .85),
        child: RadioSheetShell(
          key: const ValueKey('listen-rules-sheet'),
          title: '特征规则',
          subtitle: '谁说话不看名字猜，而是看你定的符号；没命中的句子一律由旁白读',
          onClose: () => Navigator.of(ctx).pop(),
          child: _RulesSheetBody(controller: controller),
        ),
      ),
    ),
  );
}

class _RulesSheetBody extends StatelessWidget {
  const _RulesSheetBody({required this.controller});
  final ListenController controller;

  @override
  Widget build(BuildContext context) {
    final c = controller;
    final pairs = kCommonSymbolPairs
        .where((p) => !(p[0] == '"' || p[0] == "'"))
        .take(10)
        .toList();
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        final rules = c.settings.rules;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: _boxDeco(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('快速添加：点一对括号，或自己输入符号',
                      style: TextStyle(
                          color: RadioPalette.paper,
                          fontFamily: 'NotoSerifSC',
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final p in pairs)
                        _PresetPill(
                          key: ValueKey('listen-quick-pair-${p[0]}${p[1]}'),
                          label: '${p[0]} … ${p[1]}',
                          selected: false,
                          color: RadioPalette.brass,
                          onTap: () => showListenRuleEditor(context, c,
                              initialLeft: p[0], initialRight: p[1]),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        key: const ValueKey('listen-open-rule-editor'),
                        style: _warmFilledStyle(),
                        onPressed: () => showListenRuleEditor(context, c),
                        icon: const Icon(Icons.add_rounded, size: 17),
                        label: const Text('自定义特征 / 从正文框选',
                            style: TextStyle(
                                fontFamily: 'NotoSerifSC', fontSize: 12.5)),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 6),
                  Text(
                    '右符号留空就是「开头字样」规则，例如左边填 系统： 就匹配所有以它开头的句子。嵌套括号内层角色优先；同一层按下面列表从上到下的顺序生效。',
                    style: TextStyle(
                        color: RadioPalette.paperDim.withValues(alpha: .58),
                        fontFamily: 'NotoSerifSC',
                        fontSize: 10,
                        height: 1.45),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            if (rules.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(children: [
                  Icon(Icons.waves_rounded,
                      size: 34, color: RadioPalette.brass.withValues(alpha: .4)),
                  const SizedBox(height: 8),
                  Text('还没有特征规则，所有句子都由旁白朗读',
                      style: TextStyle(
                          color: RadioPalette.paperDim.withValues(alpha: .7),
                          fontFamily: 'NotoSerifSC',
                          fontSize: 12.5)),
                ]),
              )
            else
              for (var i = 0; i < rules.length; i++) _ruleTile(context, c, rules[i], i),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              key: const ValueKey('listen-copy-cast'),
              onPressed: () => _showCopyCastDialog(context, c),
              icon: Icon(Icons.content_copy_rounded,
                  size: 15, color: RadioPalette.brass.withValues(alpha: .9)),
              label: const Text('从另一本书复制角色与特征规则',
                  style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 12)),
              style: OutlinedButton.styleFrom(
                foregroundColor: RadioPalette.brass.withValues(alpha: .92),
                side: BorderSide(color: RadioPalette.brass.withValues(alpha: .3)),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _ruleTile(
      BuildContext context, ListenController c, FeatureRule r, int index) {
    final count = c.matchedLineCount(r.id);
    final label = r.isPrefix ? '开头：${r.left}' : '${r.left} … ${r.right}';
    final roleColor = listenRoleColor(c.script, r.roleId);
    return Opacity(
      opacity: r.enabled ? 1 : .6,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.fromLTRB(12, 9, 6, 8),
        decoration: _boxDeco(active: r.enabled),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              Expanded(
                child: InkWell(
                  key: ValueKey('listen-rule-edit-${r.id}'),
                  onTap: () => showListenRuleEditor(context, c, rule: r),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: roleColor.withValues(alpha: .14),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                                color: roleColor.withValues(alpha: .4)),
                          ),
                          child: Text(label,
                              style: TextStyle(
                                  color: roleColor,
                                  fontFamily: 'NotoSerifSC',
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600)),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text('→ ${c.displayNameForRole(r.roleId)}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: RadioPalette.paper,
                                  fontFamily: 'NotoSerifSC',
                                  fontSize: 13)),
                        ),
                      ]),
                      const SizedBox(height: 3),
                      Text('本书命中 $count 句${r.enabled ? '' : ' · 已停用'}',
                          style: TextStyle(
                              color: RadioPalette.paperDim.withValues(alpha: .62),
                              fontFamily: 'NotoSerifSC',
                              fontSize: 10.5)),
                    ],
                  ),
                ),
              ),
              Switch(
                key: ValueKey('listen-rule-switch-${r.id}'),
                value: r.enabled,
                onChanged: (v) => c.setFeatureRuleEnabled(r.id, v),
                activeThumbColor: RadioPalette.lampHot,
                activeTrackColor: RadioPalette.lamp.withValues(alpha: .55),
              ),
            ]),
            Row(children: [
              Expanded(
                child: SizedBox(
                  height: 34,
                  child: DropdownButtonFormField<String>(
                    key: ValueKey('listen-rule-role-${r.id}'),
                    initialValue: c.settings.roleById(r.roleId) != null
                        ? r.roleId
                        : narratorId,
                    dropdownColor: const Color(0xFF2A1B12),
                    decoration: _fieldDeco('交给角色')
                        .copyWith(isDense: true, contentPadding: EdgeInsets.zero),
                    style: const TextStyle(
                        color: RadioPalette.paper,
                        fontFamily: 'NotoSerifSC',
                        fontSize: 12),
                    items: [
                      for (final role in c.settings.roles)
                        DropdownMenuItem<String>(
                            value: role.id, child: Text(role.name)),
                    ],
                    onChanged: (id) {
                      if (id != null) {
                        c.saveFeatureRule(
                            ruleId: r.id, left: r.left, right: r.right, roleId: id);
                      }
                    },
                  ),
                ),
              ),
              IconButton(
                tooltip: '上移（提高优先级）',
                key: ValueKey('listen-rule-up-${r.id}'),
                onPressed: index > 0 ? () => c.moveFeatureRule(r.id, -1) : null,
                icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                color: RadioPalette.brass.withValues(alpha: .85),
                disabledColor: RadioPalette.paperDim.withValues(alpha: .25),
              ),
              IconButton(
                tooltip: '下移（降低优先级）',
                key: ValueKey('listen-rule-down-${r.id}'),
                onPressed: index < c.settings.rules.length - 1
                    ? () => c.moveFeatureRule(r.id, 1)
                    : null,
                icon: const Icon(Icons.arrow_downward_rounded, size: 17),
                color: RadioPalette.brass.withValues(alpha: .85),
                disabledColor: RadioPalette.paperDim.withValues(alpha: .25),
              ),
              IconButton(
                tooltip: '删除规则',
                key: ValueKey('listen-rule-delete-${r.id}'),
                onPressed: () => c.removeFeatureRule(r.id),
                icon: Icon(Icons.delete_outline_rounded,
                    size: 17, color: RadioPalette.ribbon.withValues(alpha: .85)),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}

Future<void> showListenRuleEditor(
  BuildContext context,
  ListenController controller, {
  FeatureRule? rule,
  String initialLeft = '',
  String initialRight = '',
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: .62),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SizedBox(
        height: _sheetHeight(ctx, .82),
        child: RadioSheetShell(
          key: const ValueKey('listen-rule-editor'),
          title: rule == null ? '新建特征规则' : '编辑特征规则',
          subtitle: '特征只认符号，不认角色名；右边留空表示匹配句子开头的字样',
          onClose: () => Navigator.of(ctx).pop(),
          child: _RuleEditorBody(
              controller: controller,
              rule: rule,
              initialLeft: initialLeft,
              initialRight: initialRight),
        ),
      ),
    ),
  );
}

class _RuleEditorBody extends StatefulWidget {
  const _RuleEditorBody({
    required this.controller,
    this.rule,
    required this.initialLeft,
    required this.initialRight,
  });
  final ListenController controller;
  final FeatureRule? rule;
  final String initialLeft;
  final String initialRight;

  @override
  State<_RuleEditorBody> createState() => _RuleEditorBodyState();
}

class _RuleEditorBodyState extends State<_RuleEditorBody> {
  late final TextEditingController _left;
  late final TextEditingController _right;
  late String _roleId;
  Timer? _previewTimer;
  int? _previewCount;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final r = widget.rule;
    _left = TextEditingController(text: r?.left ?? widget.initialLeft);
    _right = TextEditingController(text: r?.right ?? widget.initialRight);
    final roles = widget.controller.settings.roles;
    _roleId = r?.roleId ??
        (roles.length > 1 ? roles[1].id : (roles.isNotEmpty ? roles.first.id : narratorId));
    _left.addListener(_schedulePreview);
    _right.addListener(_schedulePreview);
    _previewCount =
        widget.controller.previewRuleMatchCount(_left.text, _right.text);
  }

  void _schedulePreview() {
    _previewTimer?.cancel();
    setState(() => _previewCount = null);
    _previewTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      final count = widget.controller
          .previewRuleMatchCount(_left.text, _right.text);
      setState(() => _previewCount = count);
    });
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _left.dispose();
    _right.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return AnimatedBuilder(
      animation: c,
      builder: (context, _) {
        if (c.settings.roleById(_roleId) == null) {
          _roleId = narratorId;
        }
        final l = _left.text.trim();
        final count = _previewCount;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
          children: [
            Row(children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('listen-rule-left'),
                  controller: _left,
                  style: _fieldTextStyle,
                  decoration: _fieldDeco('左符号 / 开头字样', hint: '如 （ 或 系统：'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  key: const ValueKey('listen-rule-right'),
                  controller: _right,
                  style: _fieldTextStyle,
                  decoration: _fieldDeco('右符号（可留空）', hint: '如 ）'),
                ),
              ),
            ]),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final p in kCommonSymbolPairs.take(12))
                  _PresetPill(
                    key: ValueKey('listen-editor-pair-${p[0]}'),
                    label: p[0] == '"' ? '英文引号 "…"' : '${p[0]} ${p[1]}',
                    selected: _left.text == p[0] && _right.text == p[1],
                    color: RadioPalette.brass,
                    onTap: () => setState(() {
                      _left.text = p[0];
                      _right.text = p[1];
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            TextButton.icon(
              key: const ValueKey('listen-rule-from-selection'),
              onPressed: () async {
                final sug = await _showTextSelectionPicker(context, c,
                    initialChapter: c.currentChapter);
                if (sug == null || !context.mounted) return;
                setState(() {
                  _left.text = sug.left;
                  _right.text = sug.right;
                });
                if (sug.left.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('这段文字里没认出括号或冒号前缀，试试手输符号')));
                }
              },
              icon: const Icon(Icons.highlight_alt_rounded, size: 17),
              label: const Text('从正文框选文字提取特征',
                  style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 12)),
            ),
            Container(
              key: const ValueKey('listen-rule-match-preview'),
              margin: const EdgeInsets.only(top: 4, bottom: 10),
              padding: const EdgeInsets.all(10),
              decoration: _boxDeco(active: count != null && count > 0),
              child: Text(
                l.isEmpty
                    ? '左边符号不能为空'
                    : (count == null
                        ? '正在统计本书匹配句数…'
                        : (_right.text.isEmpty
                            ? '本书约有 $count 句以「$l」开头'
                            : '本书约有 $count 句包在「$l … ${ _right.text}」里')),
                key: const ValueKey('listen-rule-match-count'),
                style: TextStyle(
                    color: count != null && count > 0
                        ? RadioPalette.lampHot
                        : RadioPalette.paperDim,
                    fontFamily: 'NotoSerifSC',
                    fontSize: 12.5),
              ),
            ),
            const Text('交给哪个角色读：',
                style: TextStyle(
                    color: RadioPalette.paper,
                    fontFamily: 'NotoSerifSC',
                    fontSize: 13)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final role in c.settings.roles)
                  _RoleChoiceChip(
                    key: ValueKey('listen-rule-role-chip-${role.id}'),
                    label: role.name,
                    color: listenRoleColor(c.script, role.id),
                    selected: _roleId == role.id,
                    onTap: () => setState(() => _roleId = role.id),
                  ),
                _PresetPill(
                  key: const ValueKey('listen-rule-new-role'),
                  label: '＋ 新建角色',
                  selected: false,
                  color: RadioPalette.lamp,
                  onTap: () async {
                    final created = await _showAddRoleDialog(context, c);
                    if (created != null && mounted) {
                      setState(() => _roleId = created.id);
                    }
                  },
                ),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 44,
              child: ElevatedButton(
                key: const ValueKey('listen-rule-save'),
                style: _warmFilledStyle(),
                onPressed: (_saving || l.isEmpty)
                    ? null
                    : () async {
                        setState(() => _saving = true);
                        try {
                          await c.saveFeatureRule(
                            ruleId: widget.rule?.id,
                            left: _left.text,
                            right: _right.text,
                            roleId: _roleId,
                          );
                          if (context.mounted) {
                            Navigator.of(context).pop();
                          }
                        } catch (e) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('保存失败：$e')));
                          }
                        } finally {
                          if (mounted) setState(() => _saving = false);
                        }
                      },
                child: const Text('保存特征规则',
                    style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 14)),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _RoleChoiceChip extends StatelessWidget {
  const _RoleChoiceChip({
    super.key,
    required this.label,
    required this.color,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: selected
                ? color.withValues(alpha: .20)
                : RadioPalette.woodDeep.withValues(alpha: .45),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: selected
                    ? color.withValues(alpha: .85)
                    : RadioPalette.brass.withValues(alpha: .2)),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            _RoleDot(color: color, active: selected),
            const SizedBox(width: 6),
            Text(label,
                style: TextStyle(
                    color: selected ? RadioPalette.paper : RadioPalette.paperDim,
                    fontFamily: 'NotoSerifSC',
                    fontSize: 12,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400)),
          ]),
        ),
      );
}

// ===========================================================================
// 正文框选提取特征
// ===========================================================================

Future<FeatureSuggestion?> _showTextSelectionPicker(
  BuildContext context,
  ListenController controller, {
  int initialChapter = 0,
}) {
  return showModalBottomSheet<FeatureSuggestion>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: .65),
    builder: (ctx) => SizedBox(
      height: _sheetHeight(ctx, .8),
      child: RadioSheetShell(
        key: const ValueKey('listen-selection-sheet'),
        title: '从正文框选特征',
        subtitle: '在正文里长按并拖动选中一段文字（如带括号的句子或「系统：」开头），系统会自动拆出首尾符号',
        onClose: () => Navigator.of(ctx).pop(),
        child: _TextSelectionBody(controller: controller, initialChapter: initialChapter),
      ),
    ),
  );
}

class _TextSelectionBody extends StatefulWidget {
  const _TextSelectionBody(
      {required this.controller, required this.initialChapter});
  final ListenController controller;
  final int initialChapter;

  @override
  State<_TextSelectionBody> createState() => _TextSelectionBodyState();
}

class _TextSelectionBodyState extends State<_TextSelectionBody> {
  late int _chapter =
      widget.initialChapter.clamp(0, math.max(0, widget.controller.chapterCount - 1));
  String _selected = '';

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final chapterText = _chapter >= 0 && _chapter < c.chapterContents.length
        ? c.chapterContents[_chapter]
        : '';
    final sug = extractFeatureFromSelection(_selected);
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 6),
        child: Row(children: [
          const Text('章节：',
              style: TextStyle(
                  color: RadioPalette.paperDim, fontFamily: 'NotoSerifSC', fontSize: 12)),
          Expanded(
            child: DropdownButton<int>(
              key: const ValueKey('listen-selection-chapter'),
              isExpanded: true,
              value: _chapter,
              dropdownColor: const Color(0xFF2A1B12),
              style: const TextStyle(
                  color: RadioPalette.paper, fontFamily: 'NotoSerifSC', fontSize: 12.5),
              items: [
                for (var i = 0; i < c.chapterCount && i < 3000; i++)
                  DropdownMenuItem<int>(
                      value: i,
                      child: Text('${i + 1}. ${c.chapterTitles[i]}',
                          maxLines: 1, overflow: TextOverflow.ellipsis)),
              ],
              onChanged: (v) => setState(() {
                if (v != null) {
                  _chapter = v;
                  _selected = '';
                }
              }),
            ),
          ),
        ]),
      ),
      Expanded(
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 14),
          padding: const EdgeInsets.all(12),
          decoration: _boxDeco(),
          child: SingleChildScrollView(
            child: SelectableText(
              chapterText.isEmpty ? '（本章正文为空）' : chapterText,
              key: const ValueKey('listen-selection-text'),
              style: const TextStyle(
                  color: RadioPalette.paper,
                  fontFamily: 'NotoSerifSC',
                  fontSize: 14,
                  height: 1.7),
              onSelectionChanged: (selection, cause) {
                if (!selection.isCollapsed && selection.isValid) {
                  final s = selection.start.clamp(0, chapterText.length);
                  final e = selection.end.clamp(s, chapterText.length);
                  setState(() => _selected = chapterText.substring(s, e));
                }
              },
            ),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              _selected.isEmpty
                  ? '尚未选中文字'
                  : (sug.left.isEmpty
                      ? '已选 ${ _selected.length} 字：没识别出括号或冒号前缀'
                      : '识别出：左「${sug.left}」 右「${sug.right.isEmpty ? '留空（按开头匹配）' : sug.right}」'),
              key: const ValueKey('listen-selection-hint'),
              style: TextStyle(
                  color: sug.left.isNotEmpty
                      ? RadioPalette.lampHot
                      : RadioPalette.paperDim.withValues(alpha: .8),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 11.5),
            ),
            const SizedBox(height: 8),
            ElevatedButton(
              key: const ValueKey('listen-selection-use'),
              style: _warmFilledStyle(),
              onPressed: _selected.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(sug),
              child: const Text('用这个特征继续设置',
                  style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 13.5)),
            ),
          ],
        ),
      ),
    ]);
  }
}

// ===========================================================================
// 跨书复制角色与特征规则
// ===========================================================================

Future<void> _showCopyCastDialog(
    BuildContext context, ListenController c) =>
    showListenCopyCastSheet(context, c);

// ===========================================================================
// 播放器点一句话：特征匹配面板（主入口）
// ===========================================================================

/// 点播放器字幕任意一句（包括旁白句）弹出的面板：
/// - 自动建议这句话的特征符号（外层括号或冒号前缀），可改；
/// - 实时预览本书有多少句是这个特征；
/// - 绑定已有角色或当场新建角色（名字 + 预设档位）并保存，全书同特征立即换声；
/// - 也可只改这一句（最高优先级 override，压过特征规则）。
Future<void> showListenLineMatchSheet(
    BuildContext context, ListenController controller, int flatIndex) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: .62),
    builder: (ctx) => Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
      child: SizedBox(
        height: _sheetHeight(ctx, .86),
        child: RadioSheetShell(
          key: const ValueKey('listen-cast-sheet'),
          title: '这句话用谁的声音？',
          subtitle: '按符号特征分给角色，全书同类句子一起换；也可以只改这一句',
          onClose: () => Navigator.of(ctx).pop(),
          child: _LineMatchBody(controller: controller, flatIndex: flatIndex),
        ),
      ),
    ),
  );
}

class _LineMatchBody extends StatefulWidget {
  const _LineMatchBody({required this.controller, required this.flatIndex});
  final ListenController controller;
  final int flatIndex;

  @override
  State<_LineMatchBody> createState() => _LineMatchBodyState();
}

class _LineMatchBodyState extends State<_LineMatchBody> {
  late int _activeIndex = widget.flatIndex;
  late final TextEditingController _left;
  late final TextEditingController _right;
  late String _roleId;
  Timer? _previewTimer;
  int? _previewCount;
  bool _showNewRole = false;
  String _newRoleName = '';
  String _newPresetId = 'bright_female';
  bool _showChapterLines = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _left = TextEditingController();
    _right = TextEditingController();
    _roleId = narratorId;
    _fillForIndex(_activeIndex, init: true);
    _left.addListener(_schedulePreview);
    _right.addListener(_schedulePreview);
  }

  void _fillForIndex(int index, {bool init = false}) {
    final c = widget.controller;
    if (index < 0 || index >= c.lineCount) return;
    final seg = c.lines[index];
    final sug = suggestFeatureForSegment(seg, c.settings.rules);
    _left.text = sug.left;
    _right.text = sug.right;
    if (c.settings.roleById(seg.speakerId) != null && seg.speakerId != narratorId) {
      _roleId = seg.speakerId;
    } else if (_roleId == narratorId || c.settings.roleById(_roleId) == null) {
      final customs = [for (final r in c.settings.roles) if (r.id != narratorId) r.id];
      _roleId = customs.isNotEmpty ? customs.first : narratorId;
    }
    _previewCount = c.previewRuleMatchCount(sug.left, sug.right);
  }

  void _schedulePreview() {
    _previewTimer?.cancel();
    setState(() => _previewCount = null);
    _previewTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted) return;
      setState(() => _previewCount =
          widget.controller.previewRuleMatchCount(_left.text, _right.text));
    });
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _left.dispose();
    _right.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    if (_activeIndex >= c.lineCount) _activeIndex = c.lineCount - 1;
    if (_activeIndex < 0) {
      return const Center(
          child: Text('还没有句子', style: TextStyle(color: RadioPalette.paperDim)));
    }
    final seg = c.lines[_activeIndex];
    final speaker = c.effectiveSpeaker(_activeIndex);
    final overridden = c.isOverridden(_activeIndex);
    final count = _previewCount;
    final l = _left.text.trim();
    final rText = _right.text;

    return ListView(
      key: const ValueKey('listen-match-list'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: _boxDeco(),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              _RoleDot(color: listenRoleColor(c.script, speaker), active: true),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  '当前朗读：${c.displayNameForRole(speaker)}'
                  '${overridden ? '（已单独指定此句）' : ''}',
                  style: TextStyle(
                      color: listenRoleColor(c.script, speaker),
                      fontFamily: 'NotoSerifSC',
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600),
                ),
              ),
            ]),
            const SizedBox(height: 6),
            Text(
              seg.displayText,
              maxLines: 4,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: RadioPalette.paper,
                  fontFamily: 'NotoSerifSC',
                  fontSize: 14,
                  height: 1.5),
            ),
          ]),
        ),
        const SizedBox(height: 14),
        const Text('一、按特征匹配（全书同特征的句子一起换声）',
            style: TextStyle(
                color: RadioPalette.lampHot,
                fontFamily: 'NotoSerifSC',
                fontSize: 13.5,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextField(
              key: const ValueKey('listen-match-left'),
              controller: _left,
              style: _fieldTextStyle,
              decoration: _fieldDeco('左符号 / 开头字样'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              key: const ValueKey('listen-match-right'),
              controller: _right,
              style: _fieldTextStyle,
              decoration: _fieldDeco('右符号（可空）'),
            ),
          ),
        ]),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in kCommonSymbolPairs.take(10))
              _PresetPill(
                key: ValueKey('listen-match-pair-${p[0]}'),
                label: p[0] == '"' ? '"…"' : '${p[0]} ${p[1]}',
                selected: l == p[0] && rText == p[1],
                color: RadioPalette.brass,
                onTap: () => setState(() {
                  _left.text = p[0];
                  _right.text = p[1];
                }),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          decoration: _boxDeco(active: count != null && count > 0),
          child: Text(
            l.isEmpty
                ? '左边填上符号或开头字样（右框留空 = 按开头匹配，如「系统：」）'
                : (count == null
                    ? '正在统计本书匹配句数…'
                    : (_right.text.isEmpty
                        ? '本书约有 $count 句以「$l」开头'
                        : '本书约有 $count 句包在「$l … $rText」里')),
            key: const ValueKey('listen-match-count'),
            style: TextStyle(
                color: count != null && count > 0
                    ? RadioPalette.lampHot
                    : RadioPalette.paperDim.withValues(alpha: .85),
                fontFamily: 'NotoSerifSC',
                fontSize: 12),
          ),
        ),
        const SizedBox(height: 10),
        const Text('这段话交给哪个角色：',
            style: TextStyle(
                color: RadioPalette.paper, fontFamily: 'NotoSerifSC', fontSize: 12.5)),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final role in c.settings.roles)
              _RoleChoiceChip(
                key: ValueKey('listen-match-role-${role.id}'),
                label: role.name,
                color: listenRoleColor(c.script, role.id),
                selected: _roleId == role.id,
                onTap: () => setState(() => _roleId = role.id),
              ),
          ],
        ),
        TextButton.icon(
          key: const ValueKey('listen-match-new-role'),
          onPressed: () => setState(() => _showNewRole = !_showNewRole),
          icon: const Icon(Icons.person_add_alt_1_rounded, size: 16),
          label: Text(_showNewRole ? '收起新建角色' : '没有想要的角色？当场新建一个',
              style: const TextStyle(fontFamily: 'NotoSerifSC', fontSize: 12)),
        ),
        if (_showNewRole) _newRoleBox(c),
        const SizedBox(height: 6),
        SizedBox(
          height: 44,
          child: ElevatedButton.icon(
            key: const ValueKey('listen-match-save-rule'),
            style: _warmFilledStyle(),
            onPressed: (_saving || l.isEmpty)
                ? null
                : () async {
                    final messenger = ScaffoldMessenger.of(context);
                    setState(() => _saving = true);
                    try {
                      await c.saveFeatureRule(
                          left: _left.text, right: _right.text, roleId: _roleId);
                      // 本句若之前单独指定过，存特征时一并清掉，让用户立刻听到效果。
                      if (c.isOverridden(_activeIndex)) {
                        await c.clearOverride(_activeIndex);
                      }
                      final roleName = c.displayNameForRole(_roleId);
                      if (context.mounted) Navigator.of(context).pop();
                      messenger.showSnackBar(SnackBar(
                          content: Text('已保存特征规则，全书同特征句子已改用「$roleName」朗读')));
                    } finally {
                      if (mounted) setState(() => _saving = false);
                    }
                  },
            icon: const Icon(Icons.save_outlined, size: 17),
            label: Text('保存特征，本书匹配句都交给「${c.displayNameForRole(_roleId)}」',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontFamily: 'NotoSerifSC', fontSize: 12.5)),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(
            child: TextButton.icon(
              key: const ValueKey('listen-match-other-line'),
              onPressed: () =>
                  setState(() => _showChapterLines = !_showChapterLines),
              icon: const Icon(Icons.list_alt_rounded, size: 16),
              label: Text(_showChapterLines ? '收起本章句子列表' : '选本章其它句子做特征',
                  style: const TextStyle(fontFamily: 'NotoSerifSC', fontSize: 11.5)),
            ),
          ),
          Expanded(
            child: TextButton.icon(
              key: const ValueKey('listen-match-from-selection'),
              onPressed: () async {
                final sug = await _showTextSelectionPicker(context, c,
                    initialChapter: seg.chapter);
                if (sug == null || !context.mounted) return;
                setState(() {
                  _left.text = sug.left;
                  _right.text = sug.right;
                });
                if (sug.left.isEmpty) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('选中片段没认出括号或冒号前缀，可手动改左右框')));
                }
              },
              icon: const Icon(Icons.highlight_alt_rounded, size: 16),
              label: const Text('从正文框选符号',
                  style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 11.5)),
            ),
          ),
        ]),
        if (_showChapterLines) _chapterLinePicker(c, seg.chapter),
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 14),
          child: Divider(height: 1, color: Color(0x33C8A06A)),
        ),
        const Text('二、只改这一句（优先级最高，压过所有特征规则）',
            style: TextStyle(
                color: RadioPalette.lampHot,
                fontFamily: 'NotoSerifSC',
                fontSize: 13.5,
                fontWeight: FontWeight.w600)),
        Text('只影响当前选中的第 ${_activeIndex + 1} 句，其它句子不受影响',
            style: TextStyle(
                color: RadioPalette.paperDim.withValues(alpha: .6),
                fontFamily: 'NotoSerifSC',
                fontSize: 10.5)),
        const SizedBox(height: 8),
        if (overridden)
          _CastOption(
            key: const ValueKey('listen-pick-restore'),
            color: RadioPalette.paperDim,
            name: '恢复按特征匹配',
            detail: seg.speakerId != narratorId
                ? '这句话特征原本分给「${c.displayNameForRole(seg.speakerId)}」'
                : '回到特征规则（或旁白）的结果',
            selected: false,
            onTap: () async {
              await c.clearOverride(_activeIndex);
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
        for (final id in c.allRoleIds)
          _CastOption(
            key: ValueKey('listen-pick-$id'),
            color: listenRoleColor(c.script, id),
            name: c.displayNameForRole(id),
            detail: id == narratorId
                ? '旁白声线 · 仅这一句'
                : '${voicePresetById(c.roleVoice(id).presetId).name} · 仅这一句',
            selected: overridden && speaker == id,
            onTap: () async {
              await c.setOverride(_activeIndex, id);
              if (context.mounted) Navigator.of(context).pop();
            },
          ),
      ],
    );
  }

  Widget _newRoleBox(ListenController c) {
    final presets = voicePresets.where((p) => p.id != 'custom').toList();
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: _boxDeco(active: true),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextField(
          key: const ValueKey('listen-match-new-name'),
          style: _fieldTextStyle,
          decoration: _fieldDeco('新角色名字', hint: '例如：系统音、男主、女主'),
          onChanged: (v) => _newRoleName = v,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final p in presets)
              _PresetPill(
                key: ValueKey('listen-match-new-preset-${p.id}'),
                label: p.name,
                selected: _newPresetId == p.id,
                color: RadioPalette.lamp,
                onTap: () => setState(() => _newPresetId = p.id),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: OutlinedButton(
            key: const ValueKey('listen-match-create-role'),
            onPressed: () async {
              final role = await c.addRole(_newRoleName, presetId: _newPresetId);
              if (mounted) {
                setState(() {
                  _roleId = role.id;
                  _showNewRole = false;
                });
              }
            },
            style: OutlinedButton.styleFrom(
                foregroundColor: RadioPalette.lampHot,
                side: BorderSide(color: RadioPalette.lamp.withValues(alpha: .6))),
            child: const Text('创建并选用',
                style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 12)),
          ),
        ),
      ]),
    );
  }

  Widget _chapterLinePicker(ListenController c, int chapter) {
    final first = c.chapterFirstLine(chapter);
    var end = first;
    while (end < c.lineCount && c.lines[end].chapter == chapter) {
      end++;
    }
    final count = (end - first).clamp(0, 80);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      height: 200,
      decoration: _boxDeco(),
      child: Material(
        type: MaterialType.transparency,
        child: ListView.builder(
        itemCount: count,
        itemBuilder: (context, k) {
          final idx = first + k;
          final line = c.lines[idx];
          final active = idx == _activeIndex;
          return ListTile(
            key: ValueKey('listen-match-line-$idx'),
            dense: true,
            selected: active,
            selectedTileColor: RadioPalette.lamp.withValues(alpha: .12),
            leading: _RoleDot(color: listenRoleColor(c.script, line.speakerId)),
            title: Text(line.rawText,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: active ? RadioPalette.lampHot : RadioPalette.paper,
                    fontFamily: 'NotoSerifSC',
                    fontSize: 12)),
            onTap: () => setState(() {
              _activeIndex = idx;
              _fillForIndex(idx);
            }),
          );
        },
        ),
      ),
    );
  }
}

// ===========================================================================
// 跨书复制浮层（干净实现）
// ===========================================================================

Future<void> showListenCopyCastSheet(
    BuildContext context, ListenController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: .62),
    builder: (ctx) => SizedBox(
      height: _sheetHeight(ctx, .68),
      child: RadioSheetShell(
        key: const ValueKey('listen-copy-sheet'),
        title: '从另一本书复制角色与特征',
        subtitle: '逐句手动指定的位置不跨书复制（不同书句子位置对不上）',
        onClose: () => Navigator.of(ctx).pop(),
        child: _CopyCastBody(controller: controller),
      ),
    ),
  );
}

class _CopyCastBody extends StatefulWidget {
  const _CopyCastBody({required this.controller});
  final ListenController controller;

  @override
  State<_CopyCastBody> createState() => _CopyCastBodyState();
}

class _CopyCastBodyState extends State<_CopyCastBody> {
  List<(String, ListenSettings)>? _profiles;
  String? _selected;
  bool _merge = true;
  bool _running = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await widget.controller.listCopyableProfiles();
    if (!mounted) return;
    setState(() {
      _profiles = list;
      _selected = list.isNotEmpty ? list.first.$1 : null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final profiles = _profiles;
    return AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
          children: [
            if (profiles == null)
              const Padding(
                padding: EdgeInsets.all(28),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (profiles.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text('本机其它书还没有保存过自建角色或特征规则。\n可以先把本书的角色规则存好，再到另一本书里复制。',
                    style: TextStyle(
                        color: RadioPalette.paperDim.withValues(alpha: .75),
                        fontFamily: 'NotoSerifSC',
                        fontSize: 12.5,
                        height: 1.6)),
              )
            else ...[
              for (final entry in profiles)
                _copyBookOption(entry, selected: _selected == entry.$1),
              const SizedBox(height: 10),
              _CastOption(
                key: const ValueKey('listen-copy-merge'),
                color: RadioPalette.lamp,
                name: '追加合并到本书',
                detail: '保留本书已有角色与规则；同名角色自动改名，相同特征跳过',
                selected: _merge,
                onTap: () => setState(() => _merge = true),
              ),
              _CastOption(
                key: const ValueKey('listen-copy-replace'),
                color: RadioPalette.brass,
                name: '覆盖本书角色与特征',
                detail: '清空本书自建角色与特征规则，换成所选书的配置（旁白保留）',
                selected: !_merge,
                onTap: () => setState(() => _merge = false),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                key: const ValueKey('listen-copy-confirm'),
                style: _warmFilledStyle(),
                onPressed: (_selected == null || _running)
                    ? null
                    : () async {
                        setState(() => _running = true);
                        await widget.controller.copyCastFromBook(_selected!,
                            merge: _merge);
                        if (context.mounted) {
                          Navigator.of(context).pop();
                          ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已从另一本书复制角色与特征规则')));
                        }
                      },
                child: const Text('开始复制',
                    style: TextStyle(fontFamily: 'NotoSerifSC', fontSize: 13.5)),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _copyBookOption((String, ListenSettings) entry,
      {required bool selected}) {
    final s = entry.$2;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: InkWell(
        key: ValueKey('listen-copy-book-${entry.$1}'),
        onTap: () => setState(() => _selected = entry.$1),
        borderRadius: BorderRadius.circular(11),
        child: Container(
          padding: const EdgeInsets.all(11),
          decoration: BoxDecoration(
            color: selected
                ? RadioPalette.lamp.withValues(alpha: .14)
                : RadioPalette.woodDeep.withValues(alpha: .4),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
                color: selected
                    ? RadioPalette.lamp.withValues(alpha: .65)
                    : RadioPalette.brass.withValues(alpha: .14)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(entry.$1,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                    color: RadioPalette.paper,
                    fontFamily: 'NotoSerifSC',
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(
              '${s.roles.where((r) => r.id != narratorId).length} 个自建角色 · ${s.rules.length} 条特征规则'
              '${s.roles.where((r) => r.id != narratorId).isNotEmpty ? '：${s.roles.where((r) => r.id != narratorId).take(4).map((r) => r.name).join('、')}' : ''}',
              style: TextStyle(
                  color: RadioPalette.paperDim.withValues(alpha: .65),
                  fontFamily: 'NotoSerifSC',
                  fontSize: 11),
            ),
          ]),
        ),
      ),
    );
  }
}

class _CastOption extends StatelessWidget {
  const _CastOption({
    super.key,
    required this.color,
    required this.name,
    required this.detail,
    required this.selected,
    required this.onTap,
  });
  final Color color;
  final String name;
  final String detail;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(11),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: selected
                  ? color.withValues(alpha: .13)
                  : RadioPalette.woodDeep.withValues(alpha: .35),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                  color: selected
                      ? color.withValues(alpha: .55)
                      : RadioPalette.brass.withValues(alpha: .10)),
            ),
            child: Row(children: [
              _RoleDot(color: color, active: selected),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name,
                        style: const TextStyle(
                            color: RadioPalette.paper,
                            fontFamily: 'NotoSerifSC',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600)),
                    if (detail.isNotEmpty)
                      Text(detail,
                          style: TextStyle(
                              color: RadioPalette.paperDim.withValues(alpha: .58),
                              fontFamily: 'NotoSerifSC',
                              fontSize: 10.5)),
                  ],
                ),
              ),
              if (selected)
                Icon(Icons.check_circle_rounded, color: color, size: 18),
            ]),
          ),
        ),
      );
}

/// 目录 / 换台。
Future<void> showListenContentsSheet(
    BuildContext context, ListenController controller) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: .62),
    builder: (ctx) {
      final script = controller.script;
      final currentChapter = controller.currentChapter;
      final currentSeg = controller.currentSegment;
      return SizedBox(
        height: _sheetHeight(ctx, .78),
        child: RadioSheetShell(
          key: const ValueKey('listen-contents-sheet'),
          title: '换台 · 目录',
          subtitle:
              '共 ${controller.chapterCount} 章 · 全书 ${controller.lineCount} 句；点一章从开头接着听',
          onClose: () => Navigator.of(ctx).pop(),
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) => ListView.builder(
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 24),
              itemCount: controller.chapterCount,
              itemBuilder: (context, i) {
                final title = controller.chapterTitles[i];
                final count = script?.chapterAt(i)?.segments.length ?? 0;
                final active = i == currentChapter;
                final inChapter = active &&
                    currentSeg != null &&
                    currentSeg.chapter == i;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: InkWell(
                    key: ValueKey('listen-chapter-$i'),
                    borderRadius: BorderRadius.circular(11),
                    onTap: () {
                      controller.jumpToChapter(i);
                      Navigator.of(ctx).pop();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: active
                            ? RadioPalette.lamp.withValues(alpha: .13)
                            : RadioPalette.woodDeep.withValues(alpha: .35),
                        borderRadius: BorderRadius.circular(11),
                        border: Border.all(
                          color: active
                              ? RadioPalette.lamp.withValues(alpha: .55)
                              : RadioPalette.brass.withValues(alpha: .10),
                        ),
                      ),
                      child: Row(children: [
                        SizedBox(
                          width: 26,
                          child: Text(
                            '${i + 1}',
                            style: TextStyle(
                              color: active
                                  ? RadioPalette.lampHot
                                  : RadioPalette.brass.withValues(alpha: .65),
                              fontFamily: 'NotoSerifSC',
                              fontSize: 11.5,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: active
                                      ? RadioPalette.paper
                                      : RadioPalette.paper.withValues(alpha: .82),
                                  fontFamily: 'NotoSerifSC',
                                  fontSize: 13.5,
                                  fontWeight: active
                                      ? FontWeight.w600
                                      : FontWeight.w400,
                                  height: 1.35,
                                ),
                              ),
                              if (count > 0)
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text('$count 句',
                                      style: TextStyle(
                                          color: RadioPalette.paperDim
                                              .withValues(alpha: .48),
                                          fontFamily: 'NotoSerifSC',
                                          fontSize: 10)),
                                ),
                            ],
                          ),
                        ),
                        if (inChapter)
                          Icon(Icons.graphic_eq_rounded,
                              color: RadioPalette.lamp.withValues(alpha: .9),
                              size: 16)
                        else if (active)
                          Icon(Icons.radio_button_checked_rounded,
                              color: RadioPalette.lamp.withValues(alpha: .9),
                              size: 16),
                      ]),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
    },
  );
}

/// 给外部的指针角度换算（旋钮拖动用）。
double knobAngleForFraction(double fraction, {double sweep = math.pi * 1.5}) =>
    (fraction.clamp(0.0, 1.0) - 0.5) * sweep;
