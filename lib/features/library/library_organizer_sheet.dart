import 'package:material_ui/material_ui.dart';

import '../../models/book_data.dart';
import '../../theme/book_theme.dart';
import '../reader/reader_ui.dart';

/// 整理书架：把暂时不看的书「收起」，需要时再「放回」。
///
/// 每次点按立即生效并落盘（没有「保存」按钮）；收起只影响书架是否展示，
/// 阅读进度、书签和阅读位置都会保留。
class LibraryOrganizerSheet extends StatefulWidget {
  const LibraryOrganizerSheet({
    super.key,
    required this.books,
    required this.archived,
    required this.onChanged,
    this.onDelete,
    this.coverBuilder,
  });

  final List<BookData> books;
  final Set<int> archived;

  /// 立即生效：由外部保存并刷新书架。抛错时本面板回滚。
  final Future<void> Function(Set<int> archived) onChanged;

  /// 永久删除一本书（书库记录、进度、书签一起清掉）。抛错时本面板恢复该行。
  /// 不传则不显示删除按钮。
  final Future<void> Function(BookData book)? onDelete;

  final Widget Function(BookData book, double width, double height)?
      coverBuilder;

  @override
  State<LibraryOrganizerSheet> createState() => _LibraryOrganizerSheetState();
}

class _LibraryOrganizerSheetState extends State<LibraryOrganizerSheet> {
  late Set<int> _archived = {...widget.archived};
  bool _saving = false;

  /// 已删除（父级书库列表不会重建本面板，这里本地隐藏该行）。
  final Set<int> _removed = {};

  /// 正在删除中的书 id：行内显示转圈，禁止重复点。
  final Set<int> _deleting = {};

  Future<void> _apply(Set<int> next) async {
    if (_saving) return;
    final previous = _archived;
    setState(() {
      _archived = next;
      _saving = true;
    });
    try {
      await widget.onChanged(next);
    } catch (_) {
      if (!mounted) return;
      setState(() => _archived = previous);
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
            const SnackBar(content: Text('书架整理保存失败，请重试')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _setHidden(int id, bool hidden) {
    final next = {..._archived};
    if (hidden) {
      next.add(id);
    } else {
      next.remove(id);
    }
    _apply(next);
  }

  Future<void> _confirmDelete(BookData book) async {
    final onDelete = widget.onDelete;
    if (onDelete == null || _saving || _deleting.contains(book.id)) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final t = bookThemeOf(ctx);
        return AlertDialog(
          backgroundColor: t.sheet,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16)),
          title: Text('永久删除这本书？',
              style: TextStyle(
                  color: t.ink, fontSize: 17, fontWeight: FontWeight.w600)),
          content: Text(
              '《${book.title}》\n会从书架与书库里删掉，阅读进度和书签一并清除，无法恢复。',
              style: TextStyle(
                  color: t.inkFaint, fontSize: 13.5, height: 1.6)),
          actionsPadding: const EdgeInsets.fromLTRB(12, 0, 16, 12),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('取消', style: TextStyle(color: t.inkFaint)),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: TextButton.styleFrom(
                backgroundColor: t.accent,
                foregroundColor: t.onAccent,
                shape: const StadiumBorder(),
                padding:
                    const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
              ),
              child: const Text('永久删除',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    setState(() => _deleting.add(book.id));
    try {
      await onDelete(book);
      if (!mounted) return;
      setState(() {
        _removed.add(book.id);
        _archived = {..._archived}..remove(book.id);
        _deleting.remove(book.id);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _deleting.remove(book.id));
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(const SnackBar(content: Text('删除失败，请重试')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = bookThemeOf(context);
    final onShelf = [
      for (final b in widget.books)
        if (!_archived.contains(b.id) && !_removed.contains(b.id)) b
    ];
    final hidden = [
      for (final b in widget.books)
        if (_archived.contains(b.id) && !_removed.contains(b.id)) b
    ];
    return FractionallySizedBox(
      heightFactor: .84,
      child: Column(children: [
        PaperHandle(theme: theme),
        SheetHeader(
          theme: theme,
          title: '整理书架',
          subtitle: '「收起」只暂时拿下书架；垃圾桶图标会永久删除整本书',
          onClose: () => Navigator.pop(context),
        ),
        Divider(height: 1, color: theme.line),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
            children: [
              _groupTitle(theme, '在架 · ${onShelf.length} 本'),
              if (onShelf.isEmpty)
                _hint(theme, '书架上的书都收起了。点下面的「放回」可以重新放回书架。')
              else
                for (final book in onShelf)
                  _BookRow(
                    theme: theme,
                    book: book,
                    hidden: false,
                    coverBuilder: widget.coverBuilder,
                    actionLabel: '收起',
                    actionIcon: Icons.archive_outlined,
                    primary: false,
                    onAction:
                        _saving ? null : () => _setHidden(book.id, true),
                    onDelete: _saving || widget.onDelete == null
                        ? null
                        : () => _confirmDelete(book),
                    deleting: _deleting.contains(book.id),
                  ),
              if (hidden.isNotEmpty) ...[
                const SizedBox(height: 6),
                _groupTitle(
                  theme,
                  '已收起 · ${hidden.length} 本',
                  trailing: TextButton(
                    onPressed: _saving
                        ? null
                        : () => _apply(_archived.difference(
                            {for (final b in hidden) b.id})),
                    style: TextButton.styleFrom(
                      foregroundColor: theme.accent,
                      minimumSize: const Size(0, 32),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      textStyle: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                    child: const Text('全部放回'),
                  ),
                ),
                for (final book in hidden)
                  _BookRow(
                    theme: theme,
                    book: book,
                    hidden: true,
                    coverBuilder: widget.coverBuilder,
                    actionLabel: '放回',
                    actionIcon: Icons.unarchive_outlined,
                    primary: true,
                    onAction:
                        _saving ? null : () => _setHidden(book.id, false),
                    onDelete: _saving || widget.onDelete == null
                        ? null
                        : () => _confirmDelete(book),
                    deleting: _deleting.contains(book.id),
                  ),
              ],
            ],
          ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 6, 20, 14),
            child: InkPrimaryButton(
              theme: theme,
              label: '完成',
              onPressed: () => Navigator.pop(context),
            ),
          ),
        ),
      ]),
    );
  }

  Widget _groupTitle(BookTheme theme, String text, {Widget? trailing}) =>
      Padding(
        padding: EdgeInsets.fromLTRB(4, 12, 4, trailing == null ? 8 : 0),
        child: Row(children: [
          Expanded(
            child: Text(text,
                style: TextStyle(
                    color: theme.inkFaint,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    letterSpacing: .6)),
          ),
          if (trailing != null) trailing,
        ]),
      );

  Widget _hint(BookTheme theme, String text) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
        child: Text(text,
            style:
                TextStyle(color: theme.inkFaint, fontSize: 12.5, height: 1.5)),
      );
}

class _BookRow extends StatelessWidget {
  const _BookRow({
    required this.theme,
    required this.book,
    required this.hidden,
    required this.coverBuilder,
    required this.actionLabel,
    required this.actionIcon,
    required this.primary,
    required this.onAction,
    required this.onDelete,
    this.deleting = false,
  });

  final BookTheme theme;
  final BookData book;
  final bool hidden;
  final Widget Function(BookData book, double width, double height)?
      coverBuilder;
  final String actionLabel;
  final IconData actionIcon;
  final bool primary;
  final VoidCallback? onAction;

  /// 永久删除（需二次确认，由面板处理）。
  final VoidCallback? onDelete;
  final bool deleting;

  @override
  Widget build(BuildContext context) {
    const coverW = 42.0, coverH = 58.0;
    final cover = coverBuilder?.call(book, coverW, coverH) ??
        Container(
          color: theme.paperBack,
          alignment: Alignment.center,
          child: Icon(Icons.menu_book_outlined, size: 20, color: theme.inkFaint),
        );
    final author = book.author.trim();
    final status = hidden
        ? (author.isEmpty ? '已收起' : '$author · 已收起')
        : (author.isEmpty ? '在书架显示' : author);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
      decoration: BoxDecoration(
        color: hidden
            ? theme.paper.withValues(alpha: .5)
            : theme.paper.withValues(alpha: .92),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.line),
      ),
      child: Row(children: [
        Opacity(
          opacity: hidden ? .45 : 1,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: SizedBox(width: coverW, height: coverH, child: cover),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: hidden ? theme.inkFaint : theme.ink,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text(status,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: theme.inkFaint, fontSize: 11.5)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        _PillAction(
          theme: theme,
          label: actionLabel,
          icon: actionIcon,
          primary: primary,
          onTap: onAction,
        ),
        const SizedBox(width: 2),
        _DeleteButton(
          theme: theme,
          onTap: onDelete,
          deleting: deleting,
        ),
      ]),
    );
  }
}

/// 行尾的永久删除按钮：弱化为细线垃圾桶，删除中显示转圈。
class _DeleteButton extends StatelessWidget {
  const _DeleteButton({
    required this.theme,
    required this.onTap,
    this.deleting = false,
  });

  final BookTheme theme;
  final VoidCallback? onTap;
  final bool deleting;

  @override
  Widget build(BuildContext context) {
    if (deleting) {
      return SizedBox(
        width: 34,
        height: 34,
        child: Center(
          child: SizedBox(
            width: 15,
            height: 15,
            child: CircularProgressIndicator(
                strokeWidth: 1.8, color: theme.accent),
          ),
        ),
      );
    }
    final enabled = onTap != null;
    return Tooltip(
      message: '永久删除',
      child: Opacity(
        opacity: enabled ? 1 : .35,
        child: Material(
          color: Colors.transparent,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: SizedBox(
              width: 34,
              height: 34,
              child: Icon(Icons.delete_outline_rounded,
                  size: 18, color: theme.inkFaint),
            ),
          ),
        ),
      ),
    );
  }
}

class _PillAction extends StatelessWidget {
  const _PillAction({
    required this.theme,
    required this.label,
    required this.icon,
    required this.primary,
    required this.onTap,
  });

  final BookTheme theme;
  final String label;
  final IconData icon;
  final bool primary;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final fg = primary ? theme.onAccent : theme.ink;
    final enabled = onTap != null;
    return Opacity(
      opacity: enabled ? 1 : .45,
      child: Material(
        color: primary ? theme.accent : Colors.transparent,
        shape: StadiumBorder(
            side: BorderSide(
                color: primary ? theme.accent : theme.ink.withValues(alpha: .2))),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 4),
              Text(label,
                  style: TextStyle(
                      color: fg, fontSize: 12.5, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      ),
    );
  }
}
