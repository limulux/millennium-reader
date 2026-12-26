part of 'reader_settings_sheet.dart';

/// 内置场景选择区：纸间风声（classic）+ 4 个 5 分钟长音频场景。
///
/// 一行一个：名字 + 一句描述 + 选中态；环境音关闭时整块置灰、不可点。
class _AmbienceSceneSection extends StatelessWidget {
  const _AmbienceSceneSection({
    required this.theme,
    required this.selected,
    required this.enabled,
    required this.busy,
    required this.hasCustom,
    required this.onSelect,
  });

  final BookTheme theme;
  final AmbienceScene selected;
  final bool enabled;
  final bool busy;
  final bool hasCustom;
  final ValueChanged<AmbienceScene> onSelect;

  static IconData _iconOf(AmbienceScene scene) => switch (scene) {
        AmbienceScene.classic => Icons.air_rounded,
        AmbienceScene.rain => Icons.water_drop_outlined,
        AmbienceScene.hearth => Icons.local_fire_department_outlined,
        AmbienceScene.morning => Icons.wb_twilight_rounded,
        AmbienceScene.library => Icons.schedule_rounded,
      };

  @override
  Widget build(BuildContext context) {
    final hint = !enabled
        ? '打开环境音后可选'
        : hasCustom
            ? '正在播放自定义音频 · 点选场景切回内置试听'
            : '点选即保存，并立即试听';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(children: [
          Text('内置场景',
              style: TextStyle(
                  color: enabled ? theme.ink : theme.inkFaint,
                  fontSize: 13,
                  fontWeight: FontWeight.w600)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(hint,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.end,
                style: TextStyle(color: theme.inkFaint, fontSize: 11)),
          ),
        ]),
        const SizedBox(height: 8),
        Container(
          clipBehavior: Clip.antiAlias,
          decoration: paperCard(theme),
          child: Column(children: [
            for (var i = 0; i < AmbienceScene.values.length; i++) ...[
              if (i > 0) Divider(height: 1, indent: 50, color: theme.line),
              _AmbienceSceneTile(
                key: ValueKey('ambience-scene-${AmbienceScene.values[i].id}'),
                theme: theme,
                scene: AmbienceScene.values[i],
                icon: _iconOf(AmbienceScene.values[i]),
                selected: selected == AmbienceScene.values[i],
                enabled: enabled && !busy,
                onTap: () => onSelect(AmbienceScene.values[i]),
              ),
            ],
          ]),
        ),
      ],
    );
  }
}

class _AmbienceSceneTile extends StatelessWidget {
  const _AmbienceSceneTile({
    super.key,
    required this.theme,
    required this.scene,
    required this.icon,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final BookTheme theme;
  final AmbienceScene scene;
  final IconData icon;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final nameColor = !enabled
        ? theme.inkFaint
        : selected
            ? theme.accent
            : theme.ink;
    return Opacity(
      opacity: enabled ? 1 : .42,
      child: InkWell(
        onTap: enabled ? onTap : null,
        splashColor: theme.accent.withValues(alpha: .06),
        highlightColor: theme.accent.withValues(alpha: .04),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 9),
          child: Row(children: [
            Container(
              width: 28,
              height: 28,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected && enabled
                    ? theme.accent.withValues(alpha: .12)
                    : theme.paperBack.withValues(alpha: .7),
                border: Border.all(
                    color: selected && enabled
                        ? theme.accent.withValues(alpha: .55)
                        : theme.line),
              ),
              child: Icon(icon,
                  size: 15,
                  color: selected && enabled ? theme.accent : theme.inkFaint),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(scene.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: nameColor,
                          fontSize: 13,
                          fontWeight:
                              selected ? FontWeight.w600 : FontWeight.w500)),
                  const SizedBox(height: 2),
                  Text(scene.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: theme.inkFaint, fontSize: 11.2, height: 1.35)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              selected
                  ? Icons.check_circle_rounded
                  : Icons.radio_button_unchecked_rounded,
              size: 17,
              color: selected
                  ? (enabled ? theme.accent : theme.inkFaint)
                  : theme.inkFaint.withValues(alpha: .4),
            ),
          ]),
        ),
      ),
    );
  }
}

/// 自定义音频卡片：显示当前用的是内置场景还是本地音频，可更换/恢复内置。
class _AmbienceSourceRow extends StatelessWidget {
  const _AmbienceSourceRow({
    required this.theme,
    required this.name,
    required this.busy,
    required this.onPick,
    required this.onReset,
  });
  final BookTheme theme;
  final String? name;
  final bool busy;
  final VoidCallback onPick;
  final VoidCallback onReset;

  static ButtonStyle _buttonStyle(Color color) => TextButton.styleFrom(
        foregroundColor: color,
        minimumSize: const Size(0, 34),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        textStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
      );

  @override
  Widget build(BuildContext context) {
    final custom = name != null;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
      decoration: paperCard(theme),
      child: Row(children: [
        Icon(custom ? Icons.audiotrack_rounded : Icons.graphic_eq_rounded,
            size: 18, color: custom ? theme.accent : theme.inkFaint),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(custom ? '自定义环境音' : '自定义音频',
                  style: TextStyle(
                      color: theme.ink,
                      fontSize: 13,
                      fontWeight: FontWeight.w500)),
              const SizedBox(height: 2),
              Text(custom ? name! : '也可以选本地文件；存在时优先于内置场景',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: theme.inkFaint, fontSize: 11.5)),
            ],
          ),
        ),
        if (custom)
          TextButton(
            onPressed: busy ? null : onReset,
            style: _buttonStyle(theme.inkFaint),
            child: const Text('恢复内置'),
          ),
        TextButton(
          onPressed: busy ? null : onPick,
          style: _buttonStyle(theme.accent),
          child: Text(custom ? '更换' : '选择音频'),
        ),
      ]),
    );
  }
}

class _ToneCard extends StatelessWidget {
  const _ToneCard({
    required this.label,
    required this.paper,
    required this.ink,
    required this.selected,
    required this.outline,
    required this.accent,
    required this.muted,
    required this.onTap,
  });
  final String label;
  final Color paper, ink, outline, accent, muted;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(children: [
          AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            height: 100,
            decoration: BoxDecoration(
              color: paper,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: selected ? accent : outline, width: selected ? 2 : 1),
              boxShadow: [
                BoxShadow(
                    color: Colors.black.withValues(alpha: .10),
                    blurRadius: 8,
                    offset: const Offset(0, 3)),
              ],
            ),
            alignment: Alignment.center,
            child: Text('文',
                style: TextStyle(
                    color: ink,
                    fontSize: 30,
                    fontWeight: FontWeight.w600,
                    height: 1)),
          ),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (selected) ...[
              Container(
                  width: 5,
                  height: 5,
                  decoration:
                      BoxDecoration(color: accent, shape: BoxShape.circle)),
              const SizedBox(width: 5),
            ],
            Text(label,
                style: TextStyle(
                    color: selected ? accent : muted,
                    fontSize: 12.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    letterSpacing: .6)),
          ]),
        ]),
      );
}

class _TextureCard extends StatelessWidget {
  const _TextureCard({
    super.key,
    required this.theme,
    required this.texture,
    required this.selected,
    required this.onTap,
  });
  final BookTheme theme;
  final PaperTexture texture;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final asset = texture.asset;
    final darkPaper = theme.paper.computeLuminance() < .4;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Column(children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          height: 56,
          clipBehavior: Clip.antiAlias,
          decoration: BoxDecoration(
            color: theme.paper,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color: selected ? theme.accent : theme.line,
                width: selected ? 2 : 1),
          ),
          child: Stack(fit: StackFit.expand, children: [
            if (asset != null)
              Opacity(
                opacity: darkPaper ? .16 : .3,
                child: Image.asset(asset,
                    fit: BoxFit.cover, filterQuality: FilterQuality.low),
              ),
          ]),
        ),
        const SizedBox(height: 6),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          if (selected) ...[
            Container(
                width: 5,
                height: 5,
                decoration:
                    BoxDecoration(color: theme.accent, shape: BoxShape.circle)),
            const SizedBox(width: 5),
          ],
          Text(texture.label,
              style: TextStyle(
                  color: selected ? theme.accent : theme.inkFaint,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  letterSpacing: .4)),
        ]),
      ]),
    );
  }
}

class _SliderBlock extends StatelessWidget {
  const _SliderBlock({
    required this.title,
    required this.valueText,
    required this.theme,
    required this.child,
    this.subtitle,
  });
  final String title, valueText;
  final String? subtitle;
  final BookTheme theme;
  final Widget child;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: theme.ink,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(subtitle!,
                          style: TextStyle(
                              color: theme.inkFaint,
                              fontSize: 11.5,
                              height: 1.4)),
                    ),
                ],
              ),
            ),
            Text(valueText,
                style: TextStyle(
                    color: theme.accent,
                    fontSize: 13,
                    fontWeight: FontWeight.w600)),
          ]),
          const SizedBox(height: 2),
          SliderTheme(data: readerSliderTheme(theme), child: child),
        ],
      );
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    super.key,
    required this.theme,
    required this.title,
    required this.value,
    required this.onChanged,
    this.subtitle,
  });
  final BookTheme theme;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: TextStyle(
                        color: theme.ink,
                        fontSize: 14,
                        fontWeight: FontWeight.w500)),
                if (subtitle != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(subtitle!,
                        style: TextStyle(
                            color: theme.inkFaint,
                            fontSize: 11.5,
                            height: 1.4)),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 12),
          SwitchTheme(
            data: readerSwitchTheme(theme),
            child: Switch(value: value, onChanged: onChanged),
          ),
        ]),
      );
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.theme,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });
  final BookTheme theme;
  final IconData icon;
  final String title, subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => InkWell(
        onTap: onTap,
        splashColor: theme.accent.withValues(alpha: .06),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 13),
          child: Row(children: [
            Icon(icon, size: 20, color: theme.inkFaint),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: theme.ink,
                          fontSize: 14,
                          fontWeight: FontWeight.w500)),
                  Padding(
                    padding: const EdgeInsets.only(top: 3),
                    child: Text(subtitle,
                        style: TextStyle(
                            color: theme.inkFaint,
                            fontSize: 11.5,
                            height: 1.4)),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right, size: 18, color: theme.inkFaint),
          ]),
        ),
      );
}
