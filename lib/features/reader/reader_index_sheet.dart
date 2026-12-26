import 'package:material_ui/material_ui.dart';

import '../../library/reading_tools.dart';
import '../../models/book_data.dart';
import '../../theme/book_theme.dart';
import 'reader_ui.dart';

/// 索引卡：目录 / 书签 / 搜索 共用一张纸面浮层、三个下划线标签。
///
/// 从哪个入口进来就落在哪个标签；选择某条结果后以 [ReadingLocation] 返回。
class ReaderIndexSheet extends StatefulWidget {
  const ReaderIndexSheet({
    super.key,
    required this.bookId,
    required this.chapters,
    required this.currentChapter,
    required this.currentLocation,
    this.initialTab = 0,
  });

  final int bookId;
  final List<ChapterData> chapters;
  final int currentChapter;
  final ReadingLocation currentLocation;

  /// 0 = 目录，1 = 书签，2 = 搜索。
  final int initialTab;

  @override
  State<ReaderIndexSheet> createState() => _ReaderIndexSheetState();
}

class _ReaderIndexSheetState extends State<ReaderIndexSheet> {
  final ReadingToolsStore _store = ReadingToolsStore();
  final TextEditingController _contentsFilter = TextEditingController();
  final TextEditingController _search = TextEditingController();
  late int _tab = widget.initialTab.clamp(0, 2);
  String _query = '';
  String _searchedTerm = '';
  RegExp? _highlightPattern;
  List<ReadingLocation>? _marks;
  List<ReadingLocation>? _results;
  String? _error;
  bool _saving = false;

  static const int _searchLimit = 100;

  @override
  void initState() {
    super.initState();
    _loadMarks();
  }

  @override
  void dispose() {
    _contentsFilter.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadMarks() async {
    try {
      final marks = await _store.bookmarks(widget.bookId);
      if (mounted) {
        setState(() {
          _marks = marks;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '书签读取失败，请重新打开后重试');
    }
  }

  Future<void> _saveMarks(List<ReadingLocation> marks) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await _store.saveBookmarks(widget.bookId, marks);
      if (mounted) {
        setState(() {
          _marks = marks;
          _error = null;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _error = '书签保存失败，请重试');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  bool _same(ReadingLocation a, ReadingLocation b) =>
      a.chapter == b.chapter && a.offset == b.offset;

  void _runSearch() {
    FocusScope.of(context).unfocus();
    final term = _search.text.trim();
    setState(() {
      // 高亮用「提交搜索时的词」，而不是输入框的实时内容，
      // 否则搜完再改字，结果里的高亮会对不上。
      _searchedTerm = term;
      _highlightPattern = term.isEmpty
          ? null
          : RegExp(RegExp.escape(term), caseSensitive: false);
      _results =
          searchChapters(widget.chapters, term, limit: _searchLimit);
    });
  }

  String _wordCount(int chars) => chars >= 1000
      ? '${(chars / 1000).toStringAsFixed(1)} 千字'
      : '$chars 字';

  @override
  Widget build(BuildContext context) {
    final theme = bookThemeOf(context);
    return Column(children: [
      PaperHandle(theme: theme),
      SheetHeader(
        theme: theme,
        title: '索引',
        subtitle: '${widget.chapters.length} 章 · 目录、书签与全文搜索',
        onClose: () => Navigator.pop(context),
      ),
      SheetTabs(
        theme: theme,
        labels: const ['目录', '书签', '搜索'],
        index: _tab,
        onChanged: (i) => setState(() => _tab = i),
      ),
      Expanded(
        child: IndexedStack(
          index: _tab,
          children: [_contents(theme), _bookmarks(theme), _searchView(theme)],
        ),
      ),
    ]);
  }

  // ———————————————————— 目录 ————————————————————

  Widget _contents(BookTheme theme) {
    final query = _query.trim().toLowerCase();
    final matches = <int>[
      for (var i = 0; i < widget.chapters.length; i++)
        if (query.isEmpty ||
            widget.chapters[i].title.toLowerCase().contains(query))
          i
    ];
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: TextField(
          controller: _contentsFilter,
          style: TextStyle(color: theme.ink, fontSize: 14),
          cursorColor: theme.accent,
          decoration: readerInputDecoration(theme, '查找章节', icon: Icons.search),
          onChanged: (v) => setState(() => _query = v),
        ),
      ),
      Expanded(
        child: matches.isEmpty
            ? _EmptyHint(
                theme: theme,
                title: '没有匹配的章节',
                subtitle: '试试更短的关键词',
              )
            : ListView.builder(
                padding: const EdgeInsets.only(bottom: 12),
                itemCount: matches.length,
                itemBuilder: (context, n) {
                  final i = matches[n];
                  final chapter = widget.chapters[i];
                  final current = i == widget.currentChapter;
                  return InkWell(
                    onTap: () => Navigator.pop(
                        context, ReadingLocation(i, 0, chapter.title)),
                    splashColor: theme.accent.withValues(alpha: .06),
                    highlightColor: theme.accent.withValues(alpha: .04),
                    child: Container(
                      decoration: BoxDecoration(
                        color: current ? theme.paperBack : Colors.transparent,
                        border: Border(
                          left: BorderSide(
                              color:
                                  current ? theme.accent : Colors.transparent,
                              width: 3),
                          bottom: BorderSide(color: theme.line),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(16, 13, 16, 13),
                      child: Row(children: [
                        SizedBox(
                          width: 34,
                          child: Text(
                            '${i + 1}'.padLeft(2, '0'),
                            style: TextStyle(
                                color: current ? theme.accent : theme.inkFaint,
                                fontSize: 11,
                                letterSpacing: 1,
                                fontWeight:
                                    current ? FontWeight.w600 : FontWeight.w400),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            chapter.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                                color: theme.ink,
                                fontSize: 14.5,
                                fontWeight:
                                    current ? FontWeight.w600 : FontWeight.w400),
                          ),
                        ),
                        const SizedBox(width: 10),
                        current
                            ? Row(mainAxisSize: MainAxisSize.min, children: [
                                Container(
                                  width: 5,
                                  height: 5,
                                  decoration: BoxDecoration(
                                      color: theme.accent,
                                      shape: BoxShape.circle),
                                ),
                                const SizedBox(width: 5),
                                Text('当前',
                                    style: TextStyle(
                                        color: theme.accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600)),
                              ])
                            : Text(_wordCount(chapter.content.length),
                                style: TextStyle(
                                    color: theme.inkFaint.withValues(alpha: .8),
                                    fontSize: 10.5)),
                      ]),
                    ),
                  );
                },
              ),
      ),
    ]);
  }

  // ———————————————————— 书签 ————————————————————

  Widget _bookmarks(BookTheme theme) {
    final marks = _marks;
    final marked = marks?.any((v) => _same(v, widget.currentLocation)) ?? false;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: InkWell(
          onTap: marks == null || _saving
              ? null
              : () => _saveMarks(marked
                  ? marks
                      .where((v) => !_same(v, widget.currentLocation))
                      .toList()
                  : [...marks, widget.currentLocation]),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            decoration:
                paperCard(theme, selected: marked, radius: 12),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(children: [
              Icon(marked ? Icons.bookmark : Icons.bookmark_add_outlined,
                  size: 19, color: marked ? theme.accent : theme.inkFaint),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(marked ? '移除此页书签' : '为当前页添加书签',
                        style: TextStyle(
                            color: theme.ink,
                            fontSize: 14,
                            fontWeight: FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(widget.currentLocation.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:
                            TextStyle(color: theme.inkFaint, fontSize: 11.5)),
                  ],
                ),
              ),
              Icon(marked ? Icons.check : Icons.add,
                  size: 18, color: marked ? theme.accent : theme.inkFaint),
            ]),
          ),
        ),
      ),
      if (_error != null)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          child: Row(children: [
            Expanded(
                child: Text(_error!,
                    style: TextStyle(color: theme.accent, fontSize: 12))),
            if (marks == null)
              TextButton(
                  onPressed: _loadMarks,
                  style: TextButton.styleFrom(foregroundColor: theme.accent),
                  child: const Text('重试')),
          ]),
        ),
      Expanded(
        child: marks == null
            ? (_error != null
                ? _EmptyHint(
                    theme: theme,
                    icon: Icons.error_outline_rounded,
                    title: '暂时读不到书签',
                    subtitle: '点上方的「重试」再试一次',
                  )
                : Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: theme.accent),
                    ),
                  ))
            : marks.isEmpty
                ? _EmptyHint(
                    theme: theme,
                    icon: Icons.bookmark_border,
                    title: '还没有书签',
                    subtitle: '读到想记住的一页，点「书签」就能留下位置',
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 16),
                    itemCount: marks.length,
                    separatorBuilder: (_, __) =>
                        Divider(height: 1, color: theme.line),
                    itemBuilder: (context, i) {
                      final mark = marks[i];
                      return InkWell(
                        onTap: () => Navigator.pop(context, mark),
                        splashColor: theme.accent.withValues(alpha: .06),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(children: [
                            Icon(Icons.bookmark,
                                size: 16, color: theme.accent),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(mark.label,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: theme.ink,
                                      fontSize: 13.5,
                                      height: 1.5)),
                            ),
                            IconButton(
                              tooltip: '移除书签',
                              onPressed: _saving
                                  ? null
                                  : () => _saveMarks([...marks]..removeAt(i)),
                              icon: Icon(Icons.close,
                                  size: 17, color: theme.inkFaint),
                            ),
                          ]),
                        ),
                      );
                    },
                  ),
      ),
    ]);
  }

  // ———————————————————— 搜索 ————————————————————

  Widget _searchView(BookTheme theme) {
    final results = _results;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
        child: TextField(
          controller: _search,
          style: TextStyle(color: theme.ink, fontSize: 14),
          cursorColor: theme.accent,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => _runSearch(),
          decoration: readerInputDecoration(
            theme,
            '搜索整本书的正文',
            icon: Icons.search,
            suffix: IconButton(
              tooltip: '搜索',
              onPressed: _runSearch,
              icon: Icon(Icons.arrow_forward_rounded,
                  size: 19, color: theme.accent),
            ),
          ),
        ),
      ),
      Expanded(
        child: results == null
            ? _EmptyHint(
                theme: theme,
                icon: Icons.manage_search_rounded,
                title: '搜索全书正文',
                subtitle: '输入关键词，回车后查看命中的段落',
              )
            : results.isEmpty
                ? _EmptyHint(
                    theme: theme,
                    icon: Icons.search_off_rounded,
                    title: '没有匹配结果',
                    subtitle: '换个词试试，或检查有没有多余的空格',
                  )
                : Column(children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 6),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: Text(
                            results.length >= _searchLimit
                                ? '找到至少 $_searchLimit 处（仅显示前 $_searchLimit 处）· 点一条跳到原文位置'
                                : '找到 ${results.length} 处 · 点一条跳到原文位置',
                            style: TextStyle(
                                color: theme.inkFaint, fontSize: 11.5)),
                      ),
                    ),
                    Expanded(
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        itemCount: results.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: theme.line),
                        itemBuilder: (context, i) {
                          final hit = results[i];
                          return InkWell(
                            onTap: () => Navigator.pop(context, hit),
                            splashColor: theme.accent.withValues(alpha: .06),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    widget.chapters[hit.chapter].title,
                                    style: TextStyle(
                                        color: theme.accent,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        letterSpacing: .3),
                                  ),
                                  const SizedBox(height: 5),
                                  Text.rich(
                                    _highlight(theme, hit.label),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: theme.ink,
                                        fontSize: 13.5,
                                        height: 1.6),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ]),
      ),
    ]);
  }

  TextSpan _highlight(BookTheme theme, String text) {
    final pattern = _highlightPattern;
    if (_searchedTerm.isEmpty || pattern == null) {
      return TextSpan(text: text);
    }
    final spans = <TextSpan>[];
    var cursor = 0;
    final style = TextStyle(
      color: theme.accent,
      fontWeight: FontWeight.w600,
      decoration: TextDecoration.underline,
      decorationColor: theme.accent.withValues(alpha: .55),
      decorationThickness: 1.2,
    );
    for (final match in pattern.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      spans.add(TextSpan(
          text: text.substring(match.start, match.end), style: style));
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return TextSpan(children: spans);
  }
}

class _EmptyHint extends StatelessWidget {
  const _EmptyHint({
    required this.theme,
    required this.title,
    required this.subtitle,
    this.icon,
  });
  final BookTheme theme;
  final String title;
  final String subtitle;
  final IconData? icon;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 34, color: theme.inkFaint.withValues(alpha: .45)),
                const SizedBox(height: 12),
              ],
              Text(title,
                  style: TextStyle(
                      color: theme.ink, fontSize: 14.5, letterSpacing: .5)),
              const SizedBox(height: 6),
              Text(subtitle,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: theme.inkFaint, fontSize: 12, height: 1.6)),
            ],
          ),
        ),
      );
}
