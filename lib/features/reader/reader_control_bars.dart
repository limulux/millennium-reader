part of 'reader_screen.dart';

class _ReaderTopBar extends StatelessWidget {
  const _ReaderTopBar({
    required this.theme,
    required this.title,
    required this.onExit,
    required this.onSearch,
    required this.onListen,
    this.compact = false,
  });
  final BookTheme theme;
  final String title;
  final VoidCallback onExit;
  final VoidCallback onSearch;
  final VoidCallback onListen;

  /// 手机横屏：工具栏压薄，给正文多留一行。
  final bool compact;

  @override
  Widget build(BuildContext context) => Container(
        height: compact ? 36 : 46,
        decoration: BoxDecoration(
          color: theme.paper.withValues(alpha: .95),
          border: Border(bottom: BorderSide(color: theme.line, width: 1)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: Row(children: [
          IconButton(
            tooltip: '返回书架',
            onPressed: onExit,
            icon: Icon(Icons.arrow_back_rounded,
                color: theme.inkFaint, size: compact ? 18 : 21),
            style: IconButton.styleFrom(
              minimumSize: compact ? const Size(36, 34) : const Size(42, 42),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                  color: theme.ink.withValues(alpha: .78),
                  fontSize: compact ? 11.5 : 12.5,
                  letterSpacing: .8,
                  fontWeight: FontWeight.w500),
            ),
          ),
          IconButton(
            key: const ValueKey('reader-listen-button'),
            tooltip: '听书',
            onPressed: onListen,
            icon: Icon(Icons.headphones_rounded,
                color: theme.accent.withValues(alpha: .86),
                size: compact ? 18 : 20),
            style: IconButton.styleFrom(
              minimumSize: compact ? const Size(36, 34) : const Size(42, 42),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
          IconButton(
            tooltip: '搜索',
            onPressed: onSearch,
            icon: Icon(Icons.search_rounded,
                color: theme.inkFaint, size: compact ? 18 : 21),
            style: IconButton.styleFrom(
              minimumSize: compact ? const Size(36, 34) : const Size(42, 42),
              padding: EdgeInsets.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ]),
      );
}

class _ReaderBottomBar extends StatelessWidget {
  const _ReaderBottomBar({
    required this.theme,
    this.compact = false,
    required this.pageIndex,
    required this.pageCount,
    required this.bookProgress,
    required this.canPrevious,
    required this.canNext,
    required this.onPrevious,
    required this.onNext,
    required this.onContents,
    required this.onProgress,
    required this.onBookmark,
    required this.onSettings,
  });

  final BookTheme theme;

  /// 手机横屏：底栏压矮，图标与页码同步缩小，触控区仍 ≥ 36dp。
  final bool compact;

  final int pageIndex;
  final int pageCount;
  final double bookProgress;
  final bool canPrevious;
  final bool canNext;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onContents;
  final VoidCallback onProgress;
  final VoidCallback onBookmark;
  final VoidCallback onSettings;

  @override
  Widget build(BuildContext context) => Container(
        decoration: BoxDecoration(
          color: theme.paper.withValues(alpha: .97),
          border: Border(top: BorderSide(color: theme.line, width: 1)),
        ),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          SizedBox(
            height: compact ? 42 : 60,
            child: Row(children: [
              Expanded(
                  child: _ReaderBarItem(
                      theme: theme,
                      compact: compact,
                      icon: Icons.format_list_bulleted_rounded,
                      label: '目录',
                      onTap: onContents)),
              Expanded(
                  child: _ReaderBarItem(
                      theme: theme,
                      compact: compact,
                      icon: Icons.timeline_rounded,
                      label: '进度',
                      onTap: onProgress)),
              Expanded(
                flex: 2,
                child: Row(children: [
                  _ChevronButton(
                    theme: theme,
                    compact: compact,
                    tooltip: '上一页',
                    icon: Icons.chevron_left_rounded,
                    enabled: canPrevious,
                    onTap: onPrevious,
                  ),
                  Expanded(
                    child: Tooltip(
                      message: '查看进度',
                      child: InkWell(
                        onTap: onProgress,
                        splashColor: Colors.transparent,
                        highlightColor: Colors.transparent,
                        child: SizedBox(
                          height: compact ? 42 : 60,
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 2),
                                child: FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text.rich(
                                    TextSpan(children: [
                                      TextSpan(
                                          text: '${pageIndex + 1}',
                                          style: TextStyle(
                                              color: theme.ink,
                                              fontSize: compact ? 14 : 17,
                                              fontWeight: FontWeight.w600,
                                              height: 1.1)),
                                      const TextSpan(text: ' '),
                                      TextSpan(
                                          text: '/ $pageCount',
                                          style: TextStyle(
                                              color: theme.inkFaint,
                                              fontSize: compact ? 9 : 10.5,
                                              height: 1.1)),
                                    ]),
                                    maxLines: 1,
                                  ),
                                ),
                              ),
                              SizedBox(height: compact ? 2 : 3),
                              FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                    '全书 ${(bookProgress * 100).round()}%',
                                    maxLines: 1,
                                    style: TextStyle(
                                        color: theme.inkFaint,
                                        fontSize: compact ? 8.5 : 9.5,
                                        letterSpacing: .5)),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _ChevronButton(
                    theme: theme,
                    compact: compact,
                    tooltip: '下一页',
                    icon: Icons.chevron_right_rounded,
                    enabled: canNext,
                    onTap: onNext,
                  ),
                ]),
              ),
              Expanded(
                  child: _ReaderBarItem(
                      theme: theme,
                      compact: compact,
                      icon: Icons.bookmark_border_rounded,
                      label: '书签',
                      onTap: onBookmark)),
              Expanded(
                  child: _ReaderBarItem(
                      theme: theme,
                      compact: compact,
                      icon: Icons.tune_rounded,
                      label: '设置',
                      tooltip: '阅读设置',
                      onTap: onSettings)),
            ]),
          ),
          // 底边 2dp 朱砂线：全书位置，一眼可见。
          PaperProgressLine(
            value: bookProgress,
            height: 2,
            track: theme.ink.withValues(alpha: .07),
            fill: theme.accent,
          ),
        ]),
      );
}

class _ReaderBarItem extends StatelessWidget {
  const _ReaderBarItem({
    required this.theme,
    required this.icon,
    required this.label,
    required this.onTap,
    this.tooltip,
    this.compact = false,
  });
  final BookTheme theme;
  final bool compact;
  final IconData icon;
  final String label;
  final String? tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip ?? label,
        child: InkWell(
          onTap: onTap,
          splashColor: theme.accent.withValues(alpha: .08),
          highlightColor: theme.accent.withValues(alpha: .04),
          child: SizedBox(
            height: compact ? 42 : 60,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: compact ? 17 : 21, color: theme.inkFaint),
                SizedBox(height: compact ? 2 : 4),
                Text(label,
                    maxLines: 1,
                    style: TextStyle(
                        color: theme.inkFaint,
                        fontSize: compact ? 9.5 : 10.5,
                        letterSpacing: compact ? .2 : .5,
                        fontWeight: FontWeight.w500)),
              ],
            ),
          ),
        ),
      );
}

class _ChevronButton extends StatelessWidget {
  const _ChevronButton({
    required this.theme,
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.onTap,
    this.compact = false,
  });
  final BookTheme theme;
  final bool compact;
  final String tooltip;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: tooltip,
        onPressed: enabled ? onTap : null,
        icon: Icon(icon,
            size: compact ? 17 : 20,
            color: enabled
                ? theme.inkFaint
                : theme.inkFaint.withValues(alpha: .25)),
        style: IconButton.styleFrom(
          minimumSize: compact ? const Size(26, 30) : const Size(28, 36),
          padding: EdgeInsets.zero,
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      );
}
