# 测试与验收

## 自动化

```powershell
flutter analyze
flutter test
```

当前基线：**407 通过 / 1 跳过**（跳过项依赖不随仓库分发的私人样书），`flutter analyze` 全工程 **0 error / 0 warning / 0 info**。

测试位于 `test/`，覆盖：

| 范围 | 测试文件（示例） |
| --- | --- |
| 排版与分页 | `paginator_test.dart`、`line_breaker_test.dart`、`cooperative_pagination_test.dart`、`book_spread_test.dart` |
| 翻页物理与手势 | `page_turn_physics_test.dart`、`leaf_fold_test.dart`、`reader_corners_test.dart`、`reader_swipe_test.dart`、`reader_volume_keys_test.dart` |
| 导入与编码 | `epub_importer_test.dart`、`book_formats_import_test.dart`（HTML / Markdown / DOCX / FB2 / RTF / EPUB GBK / 分派入口）、`encoding_detector_test.dart`（GBK 长 ASCII 前言、UTF-8 单坏字节、无 BOM UTF-16、GB18030 四字节、`decodeMarkupText`、`decodeHtmlEntities`）、`large_book_stress_test.dart` |
| 书库与书架 | `library_batch_load_test.dart`、`library_delete_test.dart`、`library_landscape_test.dart`、`library_intro_test.dart`、`reading_deck_test.dart`、`spine_*_test.dart` |
| 阅读界面 | `reader_menu_test.dart`、`reader_navigation_test.dart`、`reader_preferences_test.dart`、`reader_theme_live_test.dart`、`landscape_reader_test.dart`、`image_viewer_test.dart` |
| 声音与动画 | `audio_sound_bank_test.dart`、`ambience_scene_test.dart`、`animation_polish_test.dart`、`book_open_transition_test.dart` |
| 桌面输入 | `desktop_input_test.dart`（键盘翻页、滚轮翻页、续读卡滚轮切书、纸纹条拖动 + 滚轮横滑） |

专项测试示例：

```powershell
flutter test test/reader_menu_test.dart
flutter test test/landscape_reader_test.dart
flutter test test/desktop_input_test.dart
```

如果出现 `flutter_tester exited with code=-1` / `did not complete` 之类的缓存问题，删除 `build/test_cache` 与 `build/unit_test_assets` 后重跑。

## 手机验收清单

1. 安装最新 APK，导入自己的 EPUB、TXT、HTML、Markdown、DOCX、FB2、RTF（或 GBK 编码的 TXT），确认章节切分与中文无乱码；新格式只导文字，不带图片封面。
2. 打开长书，连续翻页，检查文字是否错位、工具栏是否遮挡。
3. 从页面顶部 / 底部 / 角落拖动，松手后检查翻页或回弹。
4. 横屏查看双页比例和中缝，旋转回竖屏检查阅读位置。
5. 调整字号、纸色、纸纹、音量、触觉和动画，重启后确认偏好与进度。
6. 使用目录、进度跳转、书签和全文搜索。
7. 导入多本书，检查书架搜索、排序、隐藏和恢复。
8. 音量键翻页（Android）、开书 / 合书音效、环境音切后台恢复。

## 桌面验收清单

1. 双击 `paper_book_reader.exe`，重复启动确认只有一个窗口。
2. 点击左右 28%、按住鼠标左右拖、滚轮上下、`←` `PageUp` / `→` `PageDown` 翻页，`Esc` 回书架。
3. 设置里的纸纹条：鼠标按住拖动、悬停滚轮横滑、点击选中。
4. 续读卡上下拖 / 滚轮切书；书架列表按住鼠标拖动。

## 性能

使用 `flutter run --profile` 在目标设备观察帧耗时和内存。记录设备型号、书籍大小、页面方向、首次导入耗时和连续翻页表现。自动化通过不能替代真机对触感、音频延迟和帧率的验证。
