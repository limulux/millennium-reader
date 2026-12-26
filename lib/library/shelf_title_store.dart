import 'package:characters/characters.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 书架页左上角标题：默认「纸质书架」，点标题即可自定义。
///
/// 只保存用户自己的标题（本机 SharedPreferences，不联网）；留空或只输空格
/// 视为恢复默认。
class ShelfTitleStore {
  static const String defaultTitle = '纸质书架';
  static const int maxChars = 14;
  static const String _key = 'reader.shelf.title.v1';

  /// 规整标题：折叠连续空白、去首尾、限长；空串回退默认标题。
  static String normalize(String? value) {
    final collapsed = (value ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
    if (collapsed.isEmpty) return defaultTitle;
    final chars = collapsed.characters;
    if (chars.length <= maxChars) return collapsed;
    final cut = chars.take(maxChars).toString().trim();
    return cut.isEmpty ? defaultTitle : cut;
  }

  Future<String> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return normalize(prefs.getString(_key));
    } catch (_) {
      return defaultTitle;
    }
  }

  Future<void> save(String value) async {
    final prefs = await SharedPreferences.getInstance();
    final normalized = normalize(value);
    if (normalized == defaultTitle) {
      await prefs.remove(_key);
    } else {
      await prefs.setString(_key, normalized);
    }
  }
}
