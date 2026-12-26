# 运行与打包

## 前置条件

- Flutter SDK `>= 3.47.0`（Dart `>= 3.13.0`）
- Android：Android SDK + 兼容的 JDK（推荐 JDK 21）
- Windows 桌面：Visual Studio（勾选「使用 C++ 的桌面开发」）
- Web：Chrome / Edge

先执行 `flutter doctor` 检查环境，依赖版本以 `pubspec.lock` 为准。

## 常用命令

```powershell
flutter pub get
flutter analyze
flutter test
flutter run
```

## Android

```powershell
flutter build apk --release --target-platform android-arm64
```

APK 输出在 `build/app/outputs/flutter-apk/app-release.apk`。当前 release 配置使用 Android debug 签名，适合个人安装体验；正式发行请按 [Flutter 官方文档](https://docs.flutter.dev/deployment/android) 配置正式签名。

### 中文路径问题

项目位于含中文的路径下时，Android AOT 构建可能失败（工具链对非 ASCII 路径支持不佳）。可把源码复制到纯英文路径再构建，只保留 `pubspec.yaml`、`pubspec.lock`、`lib`、`assets`、`shaders`、`android`、`web`、`windows`、`test` 等目录，不要复制 `build`、`.dart_tool`、`.gradle`、`.tmp` 或本机 `local.properties`。

仓库自带 `tools/build_android.ps1` 会自动在系统临时目录建立纯英文路径副本、执行 `pub get` 与 release 构建，并把 APK 复制到 `releases/`：

```powershell
.\tools\build_android.ps1 -Flutter "C:\path\to\flutter\bin\flutter.bat"
```

需要已配置好 `JAVA_HOME` 与 `ANDROID_HOME`（或 `ANDROID_SDK_ROOT`）。

## Windows 桌面

```powershell
flutter build windows --release
```

产物在 `build/windows/x64/runner/Release/`，整个目录即为免安装版（双击 `paper_book_reader.exe` 运行）。桌面端的键鼠适配说明见 [DESKTOP.md](DESKTOP.md)。

构建注意：

- 先结束正在运行的 `paper_book_reader.exe`，否则链接会失败；
- 建议同样在纯英文路径下构建；
- 首次构建时 Flutter 会为插件创建符号链接；Windows 未开启开发者模式时符号链接可能失败，可在 `windows/flutter/ephemeral/.plugin_symlinks/` 下手动用 Junction 联接 `audioplayers_windows`、`file_selector_windows`、`path_provider_windows`、`shared_preferences_windows` 等插件目录。

## Web

```powershell
flutter run -d chrome
flutter build web --release
```

Web 端书库保存在浏览器 IndexedDB，偏好与进度保存在 localStorage（shared_preferences web）。浏览器不具备触觉能力，存储与文件选择行为也与原生端不同。

## 测试

```powershell
flutter test                 # 312 通过 / 1 跳过
flutter analyze              # 0 error / 0 warning / 0 info
```

如果出现 `flutter_tester exited with code=-1` / `did not complete` 之类的缓存问题，删除 `build/test_cache` 与 `build/unit_test_assets` 后重跑。
