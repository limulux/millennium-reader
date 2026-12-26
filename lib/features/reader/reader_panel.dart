import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../theme/book_theme.dart';
import 'reader_preferences.dart';

/// Reading controls use a bottom sheet on phones and a side panel in landscape.
///
/// 浮层自身的纸色跟随当前阅读外观（暖纸 / 象牙白 / 夜读）：打开设置切换纸色时，
/// 浮层与背后书页同步变化，不在夜读里突然弹出一块亮面。
Future<T?> showReaderPanel<T>(
  BuildContext context,
  WidgetBuilder builder, {
  double heightFactor = .84,
}) {
  final size = MediaQuery.sizeOf(context);
  if (size.width >= 700 && size.width > size.height) {
    return showDialog<T>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: .36),
        builder: (context) => Dialog(
              alignment: Alignment.centerRight,
              insetPadding: const EdgeInsets.all(16),
              clipBehavior: Clip.antiAlias,
              backgroundColor: Colors.transparent,
              elevation: 0,
              child: SizedBox(
                  width: math.min(420.0, size.width * 0.48),
                  height: math.min(680.0, size.height - 32),
                  child: _ReaderPanelTheme(
                      borderRadius: BorderRadius.circular(18),
                      child: builder(context))),
            ));
  }
  return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: true,
      showDragHandle: false,
      backgroundColor: Colors.transparent,
      elevation: 0,
      barrierColor: Colors.black.withValues(alpha: .38),
      builder: (context) => SizedBox(
            width: double.infinity,
            child: _ReaderPanelTheme(
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(22)),
              child: FractionallySizedBox(
                heightFactor: heightFactor,
                child: SafeArea(
                    top: false,
                    child: Padding(
                        padding: EdgeInsets.only(
                            bottom: MediaQuery.viewInsetsOf(context).bottom),
                        child: builder(context))),
              ),
            ),
          ));
}

/// 把浮层的纸色令牌与当前阅读偏好绑定，并铺一层纸面材质。
///
/// 独立预览或没有 ProviderScope 的环境（例如部分 widget 测试）退回基础纸色。
class _ReaderPanelTheme extends StatefulWidget {
  const _ReaderPanelTheme({required this.child, required this.borderRadius});
  final Widget child;
  final BorderRadius borderRadius;

  @override
  State<_ReaderPanelTheme> createState() => _ReaderPanelThemeState();
}

class _ReaderPanelThemeState extends State<_ReaderPanelTheme> {
  ReaderPreferences? _prefs;
  ProviderSubscription<ReaderPreferences>? _sub;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_sub != null) return;
    try {
      final container = ProviderScope.containerOf(context, listen: false);
      _prefs = container.read(readerPreferencesProvider);
      _sub = container.listen<ReaderPreferences>(
          readerPreferencesProvider, (previous, next) {
        if (mounted) setState(() => _prefs = next);
      });
    } catch (_) {
      _prefs = null;
    }
  }

  @override
  void dispose() {
    _sub?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final root = Theme.of(context);
    final base = root.extension<BookTheme>() ?? BookTheme.standard;
    final theme = _prefs?.apply(base) ?? base;
    return Theme(
      data: root.copyWith(extensions: <ThemeExtension<dynamic>>[theme]),
      child: Material(
        color: theme.sheet,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(borderRadius: widget.borderRadius),
        child: widget.child,
      ),
    );
  }
}
