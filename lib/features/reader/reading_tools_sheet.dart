import 'package:material_ui/material_ui.dart';

import '../../library/reading_tools.dart';
import '../../models/book_data.dart';

class ReadingToolsSheet extends StatefulWidget {
  const ReadingToolsSheet(
      {super.key,
      required this.bookId,
      required this.chapters,
      required this.current});
  final int bookId;
  final List<ChapterData> chapters;
  final ReadingLocation current;
  @override
  State<ReadingToolsSheet> createState() => _ReadingToolsSheetState();
}

class _ReadingToolsSheetState extends State<ReadingToolsSheet> {
  final _store = ReadingToolsStore();
  final _query = TextEditingController();
  List<ReadingLocation>? _marks;
  List<ReadingLocation>? _results;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final marks = await _store.bookmarks(widget.bookId);
      if (mounted) {
        setState(() {
          _marks = marks;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '书签读取失败，请重新打开后重试');
    }
  }

  Future<void> _save(List<ReadingLocation> marks) async {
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
  void _search() {
    FocusScope.of(context).unfocus();
    setState(() => _results = searchChapters(widget.chapters, _query.text));
  }

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final marks = _marks;
    final marked = marks?.any((v) => _same(v, widget.current)) ?? false;
    return DefaultTabController(
        length: 2,
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 12, 4),
            child: Row(children: [
              const Expanded(
                  child: Text('书签与搜索',
                      style: TextStyle(
                          fontSize: 22, fontWeight: FontWeight.w600))),
              IconButton(
                  tooltip: '关闭书签与搜索',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close)),
            ]),
          ),
          const TabBar(tabs: [Tab(text: '书签'), Tab(text: '全文搜索')]),
          if (_error != null)
            Padding(padding: const EdgeInsets.all(8), child: Text(_error!)),
          Expanded(
              child: TabBarView(children: [
            Column(children: [
              ListTile(
                  leading: Icon(
                      marked ? Icons.bookmark : Icons.bookmark_add_outlined),
                  title: Text(marked ? '移除此页书签' : '为当前页添加书签'),
                  onTap: marks == null || _saving
                      ? null
                      : () => _save(marked
                          ? marks
                              .where((v) => !_same(v, widget.current))
                              .toList()
                          : [...marks, widget.current])),
              const Divider(height: 1),
              Expanded(
                  child: marks == null
                      ? _error != null
                          ? Center(
                              child: TextButton(
                                  onPressed: _load,
                                  child: const Text('重试读取书签')))
                          : const Center(child: CircularProgressIndicator())
                      : marks.isEmpty
                          ? const Center(child: Text('暂无书签'))
                          : ListView.builder(
                              itemCount: marks.length,
                              itemBuilder: (context, i) {
                                final mark = marks[i];
                                return ListTile(
                                    title: Text(mark.label),
                                    onTap: () => Navigator.pop(context, mark),
                                    trailing: IconButton(
                                        tooltip: '移除书签',
                                        icon: const Icon(Icons.close),
                                        onPressed: _saving
                                            ? null
                                            : () => _save(
                                                [...marks]..removeAt(i))));
                              })),
            ]),
            Column(children: [
              Padding(
                  padding: const EdgeInsets.all(16),
                  child: TextField(
                      controller: _query,
                      decoration: InputDecoration(
                          hintText: '输入书中关键词',
                          suffixIcon: IconButton(
                              tooltip: '搜索',
                              icon: const Icon(Icons.search),
                              onPressed: _search)),
                      textInputAction: TextInputAction.search,
                      onSubmitted: (_) => _search())),
              Expanded(
                  child: _results == null
                      ? const Center(child: Text('搜索整本书的正文'))
                      : _results!.isEmpty
                          ? const Center(child: Text('没有匹配结果'))
                          : ListView.builder(
                              itemCount: _results!.length,
                              itemBuilder: (context, i) {
                                final hit = _results![i];
                                return ListTile(
                                    title: Text(
                                        widget.chapters[hit.chapter].title),
                                    subtitle: Text(hit.label,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis),
                                    onTap: () => Navigator.pop(context, hit));
                              })),
            ]),
          ])),
        ]));
  }
}
