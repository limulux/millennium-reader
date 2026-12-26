import 'package:material_ui/material_ui.dart';

import '../../theme/book_theme.dart';

/// 阅读器浮层共用的纸面样式。所有颜色都来自 [BookTheme]，不出现字面量。
BookTheme bookThemeOf(BuildContext context) =>
    Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;

/// 浮层顶部的小拖条（细、低对比，不抢纸面）。
class PaperHandle extends StatelessWidget {
  const PaperHandle({super.key, required this.theme});
  final BookTheme theme;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 10, bottom: 6),
        child: Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: theme.ink.withValues(alpha: .16),
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
      );
}

/// 浮层标题行：标题 + 可选右侧动作 + 关闭按钮。
class SheetHeader extends StatelessWidget {
  const SheetHeader({
    super.key,
    required this.theme,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onClose,
  });
  final BookTheme theme;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onClose;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 6, 10, 8),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: TextStyle(
                          color: theme.ink,
                          fontSize: 21,
                          fontWeight: FontWeight.w600,
                          height: 1.25)),
                  if (subtitle != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 3),
                      child: Text(subtitle!,
                          style: TextStyle(
                              color: theme.inkFaint,
                              fontSize: 11.5,
                              letterSpacing: .4)),
                    ),
                ],
              ),
            ),
            if (trailing != null) trailing!,
            if (onClose != null)
              IconButton(
                tooltip: '关闭',
                onPressed: onClose,
                icon: Icon(Icons.close, color: theme.inkFaint, size: 21),
              ),
          ],
        ),
      );
}

/// 下划线式分段标签：不用 ChoiceChip，减少「控件感」。
class SheetTabs extends StatelessWidget {
  const SheetTabs({
    super.key,
    required this.theme,
    required this.labels,
    required this.index,
    required this.onChanged,
  });
  final BookTheme theme;
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: theme.line)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: InkWell(
                  onTap: () => onChanged(i),
                  splashColor: Colors.transparent,
                  highlightColor: Colors.transparent,
                  hoverColor: Colors.transparent,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(labels[i],
                            style: TextStyle(
                                color: i == index ? theme.accent : theme.inkFaint,
                                fontSize: 13,
                                fontWeight:
                                    i == index ? FontWeight.w600 : FontWeight.w400,
                                letterSpacing: .6)),
                        const SizedBox(height: 8),
                        Container(
                          height: 2,
                          width: 28,
                          color: i == index ? theme.accent : Colors.transparent,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      );
}

/// 输入框外观：纸面填色 + 细描边，聚焦时描边转为朱砂。
InputDecoration readerInputDecoration(
  BookTheme theme,
  String hint, {
  IconData? icon,
  Widget? suffix,
}) =>
    InputDecoration(
      hintText: hint,
      hintStyle: TextStyle(color: theme.inkFaint, fontSize: 13.5),
      prefixIcon: icon == null
          ? null
          : Icon(icon, size: 18, color: theme.inkFaint),
      suffixIcon: suffix,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      filled: true,
      fillColor: theme.paper.withValues(alpha: .8),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: theme.line),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(color: theme.accent.withValues(alpha: .75)),
      ),
    );

/// 滑杆主题：细轨道、朱砂进度、圆形小滑块。
SliderThemeData readerSliderTheme(BookTheme theme) => SliderThemeData(
      trackHeight: 3,
      activeTrackColor: theme.accent,
      inactiveTrackColor: theme.ink.withValues(alpha: .14),
      thumbColor: theme.accent,
      overlayColor: theme.accent.withValues(alpha: .12),
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
      overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
      trackShape: const RoundedRectSliderTrackShape(),
      showValueIndicator: ShowValueIndicator.never,
    );

/// 开关主题：选中朱砂，未选中低对比描边。
SwitchThemeData readerSwitchTheme(BookTheme theme) => SwitchThemeData(
      thumbColor: const WidgetStatePropertyAll(Colors.white),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? theme.accent
              : theme.ink.withValues(alpha: .14)),
      trackOutlineColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected)
              ? theme.accent
              : theme.ink.withValues(alpha: .22)),
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
    );

/// 主操作按钮：墨色底、纸色字（夜读时自动反相）。
class InkPrimaryButton extends StatelessWidget {
  const InkPrimaryButton({
    super.key,
    required this.theme,
    required this.label,
    required this.onPressed,
    this.icon,
  });
  final BookTheme theme;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: double.infinity,
        height: 48,
        child: FilledButton(
          onPressed: onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: theme.ink,
            foregroundColor: theme.paper,
            disabledBackgroundColor: theme.ink.withValues(alpha: .2),
            disabledForegroundColor: theme.paper.withValues(alpha: .7),
            elevation: 0,
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12)),
            textStyle: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w600, letterSpacing: 1),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 18),
                const SizedBox(width: 8),
              ],
              Text(label),
            ],
          ),
        ),
      );
}

/// 朱砂主操作按钮（用于书架导入等全局动作）。
class AccentButton extends StatelessWidget {
  const AccentButton({
    super.key,
    required this.theme,
    required this.label,
    required this.onPressed,
    this.icon,
  });
  final BookTheme theme;
  final String label;
  final VoidCallback? onPressed;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        onPressed: onPressed,
        icon: icon == null ? const SizedBox.shrink() : Icon(icon, size: 19),
        label: Text(label),
        style: FilledButton.styleFrom(
          backgroundColor: theme.accent,
          foregroundColor: theme.onAccent,
          disabledBackgroundColor: theme.accent.withValues(alpha: .45),
          disabledForegroundColor: theme.onAccent.withValues(alpha: .8),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(
              fontSize: 14.5, fontWeight: FontWeight.w600, letterSpacing: .6),
        ),
      );
}

/// 细进度线：轨道始终铺满可用宽度，填充按 [value] 比例绘制。
///
/// 不依赖 Stack 子项的固有尺寸：0% 时轨道仍完整，填充宽度为 0。
class PaperProgressLine extends StatelessWidget {
  const PaperProgressLine({
    super.key,
    required this.value,
    required this.track,
    required this.fill,
    this.height = 3,
  });
  final double value;
  final Color track;
  final Color fill;
  final double height;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: height,
        width: double.infinity,
        child: LayoutBuilder(builder: (context, constraints) {
          final fraction = value.isFinite ? value.clamp(0.0, 1.0) : 0.0;
          return Stack(children: [
            Positioned.fill(child: ColoredBox(color: track)),
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: constraints.maxWidth * fraction,
              child: ColoredBox(
                  key: const ValueKey('paper-progress-fill'), color: fill),
            ),
          ]);
        }),
      );
}

/// 纸面小卡片：浮层里的设置分组、书签动作等。
BoxDecoration paperCard(BookTheme theme,
        {bool selected = false, double radius = 12}) =>
    BoxDecoration(
      color: selected ? theme.paperBack : theme.paper.withValues(alpha: .78),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(
          color: selected ? theme.accent.withValues(alpha: .65) : theme.line),
    );
