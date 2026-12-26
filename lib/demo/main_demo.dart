import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'demo_app.dart';

/// demo 入口：不依赖文件系统，可直接跑在 web 上。
///
/// 正式入口是 lib/main.dart（书架接数据库、导入接文件系统）。
void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: DemoApp()));
}
