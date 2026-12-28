part of 'library_screen.dart';

/// 横屏紧凑顶栏的图标按钮：36×36（竖屏仍用 Material 默认 48×48）。
/// 触控目标仍 ≥ 36dp；横屏宽度大，点按不易误触。
final ButtonStyle _compactIconButtonStyle = IconButton.styleFrom(
  minimumSize: const Size(36, 36),
  padding: EdgeInsets.zero,
  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
);


class _ImportButton extends StatelessWidget {
  const _ImportButton({
    required this.theme,
    required this.importing,
    required this.onTap,
  });
  final BookTheme theme;
  final bool importing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: '导入书籍',
        child: Material(
          color: theme.accent,
          borderRadius: BorderRadius.circular(26),
          elevation: 4,
          shadowColor: Colors.black45,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(26),
            child: Container(
              height: 50,
              padding: const EdgeInsets.symmetric(horizontal: 20),
              alignment: Alignment.center,
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                if (importing)
                  SizedBox(
                      width: 17,
                      height: 17,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: theme.onAccent))
                else
                  Icon(Icons.add_rounded, size: 21, color: theme.onAccent),
                const SizedBox(width: 8),
                Text(importing ? '正在导入…' : '导入书籍',
                    style: TextStyle(
                        color: theme.onAccent,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        letterSpacing: .8)),
              ]),
            ),
          ),
        ),
      );
}

class _EmptyShelf extends StatelessWidget {
  const _EmptyShelf({
    required this.query,
    required this.allHidden,
    required this.theme,
    required this.foreground,
    required this.onImport,
    required this.onOrganize,
  });
  final String query;
  final bool allHidden;
  final BookTheme theme;
  final Color foreground;
  final VoidCallback? onImport;
  final VoidCallback? onOrganize;

  @override
  Widget build(BuildContext context) {
    if (query.isNotEmpty) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.search_off_rounded,
              size: 40, color: foreground.withValues(alpha: .22)),
          const SizedBox(height: 12),
          Text('没有找到匹配的书籍',
              style: TextStyle(
                  color: foreground.withValues(alpha: .85), fontSize: 15)),
          const SizedBox(height: 6),
          Text('换个书名或作者的关键词试试',
              style: TextStyle(
                  color: foreground.withValues(alpha: .5), fontSize: 12)),
        ]),
      );
    }
    if (allHidden) {
      return Center(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.inventory_2_outlined,
              size: 44, color: foreground.withValues(alpha: .22)),
          const SizedBox(height: 14),
          Text('书架上的书都收起来了',
              style: theme.titleStyle.copyWith(
                  color: foreground.withValues(alpha: .9), fontSize: 19)),
          const SizedBox(height: 6),
          Text('阅读进度仍然保留，可在整理书架里随时恢复',
              style: TextStyle(
                  color: foreground.withValues(alpha: .55), fontSize: 12.5)),
          const SizedBox(height: 20),
          OutlinedButton.icon(
            onPressed: onOrganize,
            icon: const Icon(Icons.tune_rounded, size: 18),
            label: const Text('整理书架'),
            style: OutlinedButton.styleFrom(
              foregroundColor: foreground,
              side: BorderSide(color: foreground.withValues(alpha: .4)),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(24)),
              textStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w600,
                  letterSpacing: .6),
            ),
          ),
        ]),
      );
    }
    return Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Icon(Icons.auto_stories_outlined,
            size: 46, color: foreground.withValues(alpha: .22)),
        const SizedBox(height: 14),
        Text('书架还空着',
            style: theme.titleStyle.copyWith(
                color: foreground.withValues(alpha: .9), fontSize: 19)),
        const SizedBox(height: 6),
        Text('支持 EPUB / TXT / HTML / Markdown / DOCX / FB2 / RTF',
            textAlign: TextAlign.center,
            style: TextStyle(
                color: foreground.withValues(alpha: .55), fontSize: 12.5)),
        const SizedBox(height: 20),
        OutlinedButton.icon(
          onPressed: onImport,
          icon: const Icon(Icons.add_rounded, size: 18),
          label: Text(onImport == null ? '正在导入…' : '导入书籍'),
          style: OutlinedButton.styleFrom(
            foregroundColor: foreground,
            side: BorderSide(color: foreground.withValues(alpha: .4)),
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(24)),
            textStyle: const TextStyle(
                fontSize: 13.5, fontWeight: FontWeight.w600, letterSpacing: .6),
          ),
        ),
      ]),
    );
  }
}
