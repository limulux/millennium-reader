import 'package:material_ui/material_ui.dart';

import '../../library/reading_tools.dart';
import '../../models/book_data.dart';
import 'reader_ui.dart';

/// 独立目录面板（保留给测试与嵌入使用；阅读页使用三标签的索引卡）。
class ReaderContentsSheet extends StatefulWidget {
  const ReaderContentsSheet(
      {super.key, required this.chapters, required this.current});
  final List<ChapterData> chapters;
  final int current;

  @override
  State<ReaderContentsSheet> createState() => _ReaderContentsSheetState();
}

class _ReaderContentsSheetState extends State<ReaderContentsSheet> {
  String _query = '';
  @override
  Widget build(BuildContext context) {
    final theme = bookThemeOf(context);
    final matches = [
      for (var i = 0; i < widget.chapters.length; i++)
        if (widget.chapters[i].title
            .toLowerCase()
            .contains(_query.toLowerCase()))
          i
    ];
    return Column(children: [
      PaperHandle(theme: theme),
      SheetHeader(
        theme: theme,
        title: '目录',
        subtitle: '共 ${widget.chapters.length} 章',
        onClose: () => Navigator.pop(context),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
        child: TextField(
          style: TextStyle(color: theme.ink, fontSize: 14),
          decoration: readerInputDecoration(theme, '查找章节', icon: Icons.search),
          onChanged: (v) => setState(() => _query = v.trim()),
        ),
      ),
      Expanded(
        child: matches.isEmpty
            ? Center(
                child: Text('没有匹配的章节',
                    style: TextStyle(color: theme.inkFaint, fontSize: 13)))
            : ListView.builder(
                key: ValueKey(_query),
                itemCount: matches.length,
                itemBuilder: (context, i) {
                  final index = matches[i];
                  final selected = index == widget.current;
                  return InkWell(
                    onTap: () => Navigator.pop(context, index),
                    splashColor: theme.accent.withValues(alpha: .06),
                    child: Container(
                      decoration: BoxDecoration(
                        color:
                            selected ? theme.paperBack : Colors.transparent,
                        border: Border(
                          left: BorderSide(
                              color: selected
                                  ? theme.accent
                                  : Colors.transparent,
                              width: 3),
                          bottom: BorderSide(color: theme.line),
                        ),
                      ),
                      padding: const EdgeInsets.fromLTRB(20, 13, 18, 13),
                      child: Row(children: [
                        SizedBox(
                          width: 32,
                          child: Text('${index + 1}',
                              style: TextStyle(
                                  color:
                                      selected ? theme.accent : theme.inkFaint,
                                  fontSize: 11.5,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w400)),
                        ),
                        Expanded(
                          child: Text(widget.chapters[index].title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: theme.ink,
                                  fontSize: 14.5,
                                  fontWeight: selected
                                      ? FontWeight.w600
                                      : FontWeight.w400)),
                        ),
                        if (selected)
                          Icon(Icons.check, size: 16, color: theme.accent),
                      ]),
                    ),
                  );
                })),
    ]);
  }
}

class ReaderProgressSheet extends StatefulWidget {
  const ReaderProgressSheet(
      {super.key, required this.chapters, required this.current});
  final List<ChapterData> chapters;
  final ReadingLocation current;
  @override
  State<ReaderProgressSheet> createState() => _ReaderProgressSheetState();
}

class _ReaderProgressSheetState extends State<ReaderProgressSheet> {
  late final List<int> _starts = _chapterStarts();
  late final int _total = _starts.last;
  late double _value = _initialValue();

  double _initialValue() {
    if (widget.chapters.isEmpty) return 0;
    final chapter = widget.current.chapter.clamp(0, widget.chapters.length - 1);
    final length = widget.chapters[chapter].content.length;
    final offset = widget.current.offset.clamp(0, length);
    return ((_starts[chapter] + offset) / _total).clamp(0.0, 1.0);
  }

  List<int> _chapterStarts() {
    final starts = <int>[0];
    for (final chapter in widget.chapters) {
      starts.add(
          starts.last + (chapter.content.isEmpty ? 1 : chapter.content.length));
    }
    return starts;
  }

  ReadingLocation get _location {
    if (widget.chapters.isEmpty) return const ReadingLocation(0, 0, '');
    final position = (_value * _total).round().clamp(0, _total - 1);
    var lo = 0, hi = widget.chapters.length;
    while (lo + 1 < hi) {
      final mid = (lo + hi) ~/ 2;
      if (_starts[mid] <= position) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return ReadingLocation(
        lo,
        (position - _starts[lo]).clamp(0, widget.chapters[lo].content.length),
        widget.chapters[lo].title);
  }

  @override
  Widget build(BuildContext context) {
    final theme = bookThemeOf(context);
    final location = _location;
    final percent = (100 * _value).round();
    return Column(children: [
      PaperHandle(theme: theme),
      SheetHeader(
        theme: theme,
        title: '阅读进度',
        subtitle: '拖动滑杆选择位置，确认后再跳转',
        onClose: () => Navigator.pop(context),
      ),
      Expanded(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 内容可滚动，按钮固定在底部：小屏或大字号下不会溢出。
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          Text('$percent%',
                              style: TextStyle(
                                  color: theme.accent,
                                  fontSize: 44,
                                  height: 1.0,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -1)),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(location.label,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: theme.ink,
                                        fontSize: 15,
                                        fontWeight: FontWeight.w500)),
                                const SizedBox(height: 4),
                                Text('全书进度 $percent%',
                                    style: TextStyle(
                                        color: theme.inkFaint, fontSize: 12)),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Text(
                          '第 ${location.chapter + 1} / ${widget.chapters.length} 章',
                          style: TextStyle(
                              color: theme.inkFaint, fontSize: 11.5)),
                      const SizedBox(height: 6),
                      SliderTheme(
                        data: readerSliderTheme(theme),
                        child: Slider(
                          value: _value,
                          onChanged: (v) => setState(() => _value = v),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('开头',
                                style: TextStyle(
                                    color: theme.inkFaint, fontSize: 10.5)),
                            Text('结尾',
                                style: TextStyle(
                                    color: theme.inkFaint, fontSize: 10.5)),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 10),
                        decoration: paperCard(theme),
                        child: Row(children: [
                          Icon(Icons.bookmark_border,
                              size: 16, color: theme.inkFaint),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text('跳转后从这一章的这个位置继续阅读',
                                style: TextStyle(
                                    color: theme.inkFaint, fontSize: 11.5)),
                          ),
                        ]),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
              InkPrimaryButton(
                theme: theme,
                label: '前往此处',
                onPressed: () => Navigator.pop(context, location),
              ),
            ],
          ),
        ),
      ),
    ]);
  }
}
