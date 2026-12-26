import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../theme/book_theme.dart';
import 'debug_flags.dart';

/// 调试面板：逐模块开关 + 光影降级档位 + 时间加速。
///
/// 这是「每个模块可独立验收」的入口：关掉某一项就能单独看它对沉浸感的贡献。
class DebugPanel extends ConsumerWidget {
  const DebugPanel({super.key});

  static Future<void> show(BuildContext context) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const DebugPanel(),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final flags = ref.watch(debugFlagsProvider);
    final notifier = ref.read(debugFlagsProvider.notifier);
    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;

    final groups = <String, List<(String, String, bool)>>{
      '翻页': <(String, String, bool)>[
        ('pageTurn', '折页翻页', flags.pageTurn),
        ('pageTurnShadow', '翻页阴影', flags.pageTurnShadow),
        ('pageThickness', '纸页厚度高光', flags.pageThickness),
        ('backlight', '纸背透光', flags.backlight),
      ],
      '细节打磨': <(String, String, bool)>[
        ('inkNoise', '油墨噪点', flags.inkNoise),
        ('cornerCurl', '页角卷曲', flags.cornerCurl),
        ('turnRandomness', '翻页随机扰动', flags.turnRandomness),
        ('irregularSelection', '不规则选中高亮', flags.irregularSelection),
        ('chapterTitleSpacing', '章首留白', flags.chapterTitleSpacing),
        ('bookCloseAnimation', '合书动画', flags.bookCloseAnimation),
      ],
      '声音': <(String, String, bool)>[
        ('sound', '翻页声', flags.sound),
        ('haptic', '触觉反馈', flags.haptic),
        ('ambience', '环境音', flags.ambience),
      ],
      '光影': <(String, String, bool)>[
        ('lighting', '环境光影', flags.lighting),
      ],
      '调试': <(String, String, bool)>[
        ('showPhysicsOverlay', '物理叠加层', flags.showPhysicsOverlay),
        ('freezeSeed', '固定随机种子', flags.freezeSeed),
        ('autoDegrade', '掉帧自动降级', flags.autoDegrade),
      ],
    };

    return DraggableScrollableSheet(
      initialChildSize: 0.7,
      maxChildSize: 0.92,
      minChildSize: 0.4,
      expand: false,
      builder: (context, controller) {
        // 用 Material 而不是 Container + DecoratedBox：
        // SwitchListTile 的背景与水波纹画在最近的 Material 上，
        // 中间夹一层带底色的 DecoratedBox 会把它们遮住（Material 3 会直接断言）。
        return Material(
          color: theme.paper,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
          child: ListView(
            controller: controller,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
            children: <Widget>[
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: theme.inkFaint.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Text('调试面板', style: theme.titleStyle.copyWith(fontSize: 18)),
              const SizedBox(height: 4),
              Text(
                '逐项开关，单独验收每个真实感模块',
                style: TextStyle(color: theme.inkFaint, fontSize: 12),
              ),
              const SizedBox(height: 12),
              for (final entry in groups.entries) ...<Widget>[
                Padding(
                  padding: const EdgeInsets.only(top: 14, bottom: 4),
                  child: Text(
                    entry.key,
                    style: TextStyle(
                      color: theme.inkFaint,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                for (final item in entry.value)
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(item.$2,
                        style: TextStyle(color: theme.ink, fontSize: 14)),
                    value: item.$3,
                    onChanged: (_) => notifier.toggle(item.$1),
                  ),
              ],
              const SizedBox(height: 8),
              Text('光影档位',
                  style: TextStyle(
                    color: theme.inkFaint,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  )),
              const SizedBox(height: 6),
              SegmentedButton<ShaderTier>(
                segments: const <ButtonSegment<ShaderTier>>[
                  ButtonSegment(value: ShaderTier.full, label: Text('full')),
                  ButtonSegment(
                      value: ShaderTier.reduced, label: Text('reduced')),
                  ButtonSegment(value: ShaderTier.off, label: Text('off')),
                ],
                selected: <ShaderTier>{flags.lightingTier},
                onSelectionChanged: (s) => notifier.setLightingTier(s.first),
              ),
              const SizedBox(height: 14),
              Text('时间加速（光影演示）',
                  style: TextStyle(
                    color: theme.inkFaint,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  )),
              const SizedBox(height: 6),
              Wrap(
                spacing: 8,
                children: <Widget>[
                  for (final (label, value) in <(String, double)>[
                    ('真实时间', 1.0),
                    ('1 分钟 = 1 小时', 60.0),
                    ('1 分钟 = 1 天', 1440.0),
                  ])
                    ChoiceChip(
                      label: Text(label),
                      selected: flags.timeAcceleration == value,
                      onSelected: (_) => notifier.setTimeAcceleration(value),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
