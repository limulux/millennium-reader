# 架构与数据

## 代码地图

| 目录 | 职责 |
| --- | --- |
| `lib/main.dart` | 应用启动、主题、全局滚动行为、全局帧预算监测 |
| `lib/features/library` | 书架入口、导入、续读堆叠卡、整理、搜索、冷启动入场 |
| `lib/features/reader` | 阅读屏幕、顶底栏、菜单、目录 / 书签 / 搜索 / 进度、设置 |
| `lib/import` | 统一导入入口（`book_importer.dart`）、编码检测与纠错（`encoding_detector.dart`）、HTML 实体还原，以及 EPUB / TXT / HTML / Markdown / DOCX / FB2 / RTF 解析与章节切分 |
| `lib/library` | 本地书库、进度、书签、排序与平台存储 |
| `lib/layout` | 避头尾、断行、分页、横屏双页配对 |
| `lib/physics` | 翻页运动状态和释放行为 |
| `lib/render` | 书壳、曲面翻页、文字图层、纸面渲染 |
| `lib/shelf` | 书脊、封面、书架和取书交互 |
| `lib/audio`、`lib/lighting` | 声音（音效、环境音）与环境光影 |
| `lib/tts` | 语音引擎：Android / Web 本机 TTS、Edge 云端神经音色、失败回退与原生队列 |
| `lib/listen` | 听书脚本（分句 + 特征规则匹配）、角色与声线预设、预加载队列、播放控制器 |
| `lib/features/listen` | 木质收音机听书页、声线台、特征规则编辑、点句匹配面板 |
| `lib/theme`、`lib/debug`、`lib/perf` | 主题参数、调试开关、性能监测 |
| `android/`、`windows/`、`web/` | 三端平台工程 |
| `shaders/ambient_light.frag` | 全屏环境光影着色器 |

## 数据流

- **导入**：通过 `file_selector` 读取文件（`kBookImportExtensions` 10 个扩展名），`parseBookFile` 按扩展名分派：EPUB 走 OPF / 章节解析，TXT 解码后按「第X章」切分，HTML / Markdown / DOCX / FB2 / RTF 先解析成带标题层级的文本块（`TextBlock`），再由 `parseBlocks` 统一切章（≥2 个 1–3 级标题按块切章；只有 1 个标题时先看文本能否按「第X章」切出 ≥2 章，否则该标题作唯一章名）。全部在 `compute` isolate 中完成，不阻塞 UI。新格式只导文字，不含图片与封面。
- **存储**：原生端每本书一个 JSON 记录（`reader_library.json.books/<id>.json`），Web 端整库存 IndexedDB；阅读位置、书签、偏好写入 `SharedPreferences`。修改数据格式时保留旧数据迁移路径（`reader_library.json` 旧格式会自动迁移）。
- **渲染**：阅读屏幕按字符偏移恢复位置，排版结果交给分页器与 `CustomPainter`；横屏满足宽高条件时配对相邻页面；翻页几何与文字图层分离，翻页时复用静态文字绘图。
- **状态**：阅读偏好、书库、调试开关由 Riverpod 管理并持久化；设置变更通过主题指纹驱动当前页即时重绘。
- **听书**：分句、角色与特征规则全部本地计算；朗读默认走 Edge TTS 云端音色，失败自动退回本机 TTS，云端合成结果按 `voice|rate|pitch|text` 缓存到应用缓存目录，预取窗口为当前句 + 后 4 句。
- **内置样书**：`ReaderLibrary.builtinBooks` 默认为空，仓库不附带任何书籍；把自己的 EPUB 放入 `assets/books/` 并在 `pubspec.yaml` 与 `builtinBooks` 中登记即可启用自动入架。

## 性能约定

- 不在每帧重新解析书籍或重新排版；长章节使用协作分页路径。
- 调整尺寸、字号或行距会触发重新布局；翻页渲染复用文字绘图。
- 每本书独立 `RepaintBoundary`；书脊解析、宽度、取色、排序结果做 memo 化。
- 环境光着色器低频重绘（18 秒）并在切后台时暂停；静止页零开销。
- 详见 [PERF_AUDIT.md](PERF_AUDIT.md)。

## 入口说明

正常运行入口为 `lib/main.dart`；`lib/demo` 保留早期演示与本地样书加载代码（样书资源不随仓库分发，缺失时自动跳过）。
