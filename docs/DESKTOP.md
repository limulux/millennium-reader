# Windows 桌面版

同一份 Flutter 工程原生构建的 Windows x64 桌面版，界面、阅读、书架、音频、导入逻辑与移动端一致，额外增加了 Windows 平台壳、键鼠输入与滚动适配。免安装，双击 `paper_book_reader.exe` 即可运行。

## 桌面专属改动

| 位置 | 改动 |
| --- | --- |
| `windows/` | Flutter Windows 平台壳：窗口 1180×820、标题「纸书阅读器」、最小窗口 480×560（按 DPI 缩放）、中文版本资源与多尺寸应用图标、MSVC `/utf-8` 选项 |
| `windows/runner/main.cpp` | 单实例互斥体：重复启动不再开第二个窗口，而是把已有窗口带到前台，避免两个实例争抢同一份书库 / 偏好 |
| `lib/main.dart` | `desktopScrollBehavior`：默认 `MaterialScrollBehavior` 的 `dragDevices` 不含鼠标，桌面端鼠标按住列表拖动无效；这里放开全部指针设备拖动 |
| `lib/features/reader/reader_settings_sheet.dart` | 横向纸纹条包 `Listener(onPointerSignal)`：把纵向滚轮转成横向滚动，并抢在父列表之前注册，滚轮只滚纸纹、不会滚走设置页 |
| `lib/features/reader/reader_screen.dart` | `Focus(onKeyEvent)` 键盘翻页（`←` `PageUp` 上一页，`→` `PageDown` 下一页，`Esc` 合书）；`Listener(onPointerSignal)` 滚轮翻页（累计 dy ≥ 36 且 180 ms 冷却，260 ms 无事件归零，防触控板抖动）；硬件音量键回调只保留音量键 |
| `lib/features/library/reading_deck.dart` | 续读卡 `Listener(onPointerSignal)` 滚轮上下切书（与上下拖动并存），只有一本书或动画中时不抢滚轮 |
| `test/desktop_input_test.dart` | 4 条桌面输入测试：键盘翻页（含长按不连翻、其它键不抢）、滚轮翻页（含小抖动不翻）、续读卡滚轮切书、纸纹条鼠标拖动 + 滚轮横滑 |

## 桌面操作方式

- **翻页**：点页面左 28% / 右 28%；鼠标左键按住左右拖；滚轮向下下一页 / 向上上一页；`←` `PageUp` / `→` `PageDown`
- **工具栏**：点页面中间 44% 显隐（底栏：目录 / 进度 / 上一页 / 页码 / 下一页 / 书签 / 设置）
- **设置**：窗口较宽（宽 ≥ 700 且宽 > 高）时为右侧浮层 Dialog，竖屏为底部抽屉；「纸张质感」12 种可按住鼠标拖、滚轮横滑、点击选中
- **书架**：续读卡上下拖 / 滚轮切书；列表可按住鼠标拖动滚动；书脊单击抽书
- **返回书架**：顶栏 `←` 或 `Esc`（浮层打开时 `Esc` 先关浮层）
- 空格键不绑定翻页（会激活聚焦控件弹出面板，桌面版刻意不抢）

## 数据位置

`%APPDATA%\com.paperreader\纸书阅读器\`（`reader_library.json`、`reader_library.json.books\`、`shared_preferences.json`）。删除该目录即可恢复首次启动状态。

## 构建

```powershell
flutter pub get
flutter build windows --release
```

产物位于 `build/windows/x64/runner/Release/`，把整个目录打包即可分发。

构建注意：

- 构建前先结束正在运行的 `paper_book_reader.exe`；
- 建议在纯英文路径下构建（中文路径下 `flutter test` 可能触发 `impellerc` 崩溃）；
- 未开启 Windows 开发者模式时插件符号链接可能失败，可在 `windows/flutter/ephemeral/.plugin_symlinks/` 下手动用 `New-Item -ItemType Junction` 联接各插件目录；
- 覆盖同步代码后如测试报 `flutter_tester exited with code=-1`，删除 `build/test_cache` 与 `build/unit_test_assets`。
