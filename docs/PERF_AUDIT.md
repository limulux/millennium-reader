# 1.0 性能 / 发热 / 功耗审计（PERF_AUDIT_1.0）

> 审计对象：本项目 `lib/` 与相关测试。
> 审计时的版本：0.2.6+17（为发 1.0.0 做准备）。原则：**不改功能、不改视觉、绝不改丢任何东西**。
> 本文件里的「修复前」数据来自改动前的 `lib/` 快照；「修复后」是本次实际落盘的代码。

---

## 0. 结论（先看这里）

| # | 发现 | 影响 | 状态 |
|---|---|---|---|
| 1 | **滚动时每排书脊被连带整排重画**：柔光随滚动每帧重画，而书脊和柔光同处 ListView item 的同一个 RepaintBoundary；整排书脊每帧重走 `SpinePainter.paint`（布纹 shader + 几十个渐变 + 全部字形） | 书架滚动掉帧 / 发热的**第一热路径**（实测：滚动一次 6 本书多触发 6 次 spine paint → 修复后 0 次） | ✅ 已修（每本书独立 RepaintBoundary；柔光 painter 直接监听 ScrollController） |
| 2 | **书脊解析/短标签/配色/宽度/排序每次 build 都重复解析**：`parseSpineTitle` 内含 20+ 个 RegExp 与多轮字符串重写；`Bookshelf.build`、每个 `BookSpineTile.build`、每次 `SpinePainter.paint`、`compareShelfTitles` 排序都在调 | 每帧/每次 build/每次排序的 CPU 与分配；中低端机开书/搜索/排序掉帧 | ✅ 已修（纯函数 memo：parse 87.7×、宽度 26.7×、底色 204.9×、按书名排序 37.2×、`SpinePainter.paint` 1.9×；见 §1.1） |
| 3 | **封面烘焙 `revision` 全局重建 + 缓存满后反复重烘**：每烘好一张，所有 `BookCoverView`（包括静止时根本看不见封面的书）都被 `ValueListenableBuilder` 重建；`_images` 达 72 张后每本书每次 build 都会再录一张封面再丢弃 | 书架静止后仍持续有 CPU 工作（发热/耗电）；书多或视口变化后空转更明显 | ✅ 已修（去掉全局监听；缓存满记 `_skipped` 短路；解码图缓存上限 24 并释放） |
| 4 | **`ShelfTheme` 没有值相等**：`shelfTheme.scaled(k)` 每次 build 新建实例，painter 的 `shouldRepaint` 判 `old.shelfTheme != shelfTheme` 恒真 | LibraryScreen 每次 `setState`（搜索输入、排序、开书锁定…）都让整面木柜 + 所有书脊重画 | ✅ 已修（`==`/`hashCode` 值相等，含 palette 内容比较） |
| 5 | **启动后一次性 CPU 峰值**：`_prewarmSceneTextures` 预热最多 4 本书的 3D 纹理（每本 3 张 560×800 `toImage`）、`ShaderWarmup` acquire 最近一本、`_prewarmReaderLayout` 预分页、首屏每本可见书排队烘焙封面（每张间隔 40ms） | 启动后 0.4–1s+ 主线程持续有工作（发热/耗电、可能与首屏交互抢帧）。这是「首开流畅」的必要投入，**未改**，由作者决策 | 📝 已量化，未改（见 F-05） |
| 6 | **阅读页同步分页**：章节 ≤16000 字时在 `build` 的 `_ensureLayout` 里同步 `paginate`，`_rebuildLayers` 还会为相邻短章节同步分页 | 首次打开非预热书 / 切章 / 改字号时单帧卡顿（页面挂载时正好在开书动画中段） | 📝 未改（reader 不在本任务写范围），给出建议 R1 |
| 7 | **翻页/开书动画每帧分配**：`PageTurnPainter` 每帧 new 多组渐变/Paint/Offset 列表/Path；`BookSceneRenderer` 每帧 new faces 记录、Path、99 个投影点与 Vertices | 翻页/开合书时 GC 抖动与 CPU；中低端机掉帧 | 📝 未改，给出建议 R2/R3 |
| 8 | **`CoverBakeCache` 的 72 张 `ui.Image` 从不释放**（不受 `imageCache.maximumSizeBytes = 48MB` 约束；高 DPR 大屏单张可达 MB 级） | 内存占用 / GC 压力；低内存机可能被系统杀 | 📝 未改（运行中释放有崩图风险），给出建议 R5 |
| 9 | **`AmbientLightOverlay` 的 clock 被 `_LightPainter` 构造时捕获**，`_onTick` 只 `_repaint.value++` 不重建 → 环境光时间实际静止 | 光影不随时间流动（功能 bug，非性能） | ✅ 已由作者在 `lib/lighting/ambient_light_overlay.dart` 修复（到阈值 `setState`，`shouldRepaint` 比较 `clock`；顺手降为 18s 一次） |

**待机功耗**：书架静止后没有常驻 Ticker / 高频定时器（`TweenAnimationBuilder` 只 460ms；封面烘焙队列与预热是一次性的）。阅读页的常驻定时器只有环境光 6s 检查（实际重绘已由 作者 降到 18s 一次）与鸟鸣 9–26s 一次，量级可忽略。**发热/耗电主要来自：滚动重绘（已修）、书脊重复解析（已修）、启动预热/烘焙的一次性工作（未改）、翻页/开书动画。**

**另（作者在收尾阶段指派，读者新报「横屏模式比例有问题」）**：已完成书架页横屏自适应（紧凑 chrome + 紧凑续读卡 + 让书架完整露出一排），竖屏参数不变；详见 §2.7，测试 `test/library_landscape_test.dart`。这属于布局改动，与上面的性能结论互不影响。

**没有在真机上量 FPS / 瓦数**：本次只有测试引擎里的相对 micro-bench、`debugOnProfilePaint` 重绘计数与测试通过数。数字用于证明「省掉了哪些重复工作」，**不能当作真实帧时间**。真机验证建议见 §6。

---

## 1. 审计方法与实测数据

### 1.1 读码范围

完整读过：`lib/main.dart`、`lib/shelf/**`（`spine_painter`、`spine_title`、`bookshelf`、`cover_bake`、`cover_design`、`cover_generator`、`cover_image_*`）、`lib/features/library/**`、`lib/library/**`、`lib/render/**`（`book_scene_renderer`、`page_turn_painter`、`spread_page_painter`、`page_text_layer`、`page_painter`、`curved_page_renderer`、`page_turn_controller`、`book_open_transition`、`book_close_transition`、`shader_warmup`、`leaf_fold`、`page_theme_fingerprint`、`book_scene_geometry`、`book_viewport`、`image_decode_size`；`paper_finish` 与 `texture_store` 只读，未改）、`lib/theme/shelf_theme.dart`、`lib/theme/book_theme.dart`、`lib/models/**`、`lib/debug/**`、`lib/perf/frame_budget.dart`；只读通读 `lib/features/reader/**`、`lib/audio/**`、`lib/lighting/**`、`lib/layout/**`、`lib/import/**`、`lib/physics/**`、`lib/demo/**`、`lib/randomness/**`。

### 1.2 测量手段（都是临时的，未留在交付物里）

1. **重绘计数**：用 Flutter 自带调试钩子 `debugOnProfilePaint`（`package:flutter/rendering.dart`，只在 assert 里回调，release 无开销）统计真正被 paint 的 `RenderCustomPaint`：
   - `painter is SpinePainter` → 书脊重绘次数；
   - `painter is ShelfLampPainter` → 柔光重绘次数。
   这个能力保留成了正式回归测试 `test/shelf_repaint_test.dart`。
2. **micro-bench**：把改动前的 `lib/` 快照放在 `.tmp/perf_before/lib`，写临时 `test/perf_micro_bench.dart`，在**同一进程**里交替测「旧快照函数」与「当前函数」，各先 warm 再计时。测完删除了临时 bench 文件（它依赖 `.tmp` 快照，不适合留在交付里）。数字是桌面测试引擎（Ahem 字体、无真实 GPU）下的相对量级。
3. **启动预热探针**：临时 `test/perf_startup_probe.dart` 计时 `BookSceneTextures.create` ×4 与 `CoverBakeCache.ensure` ×6（含排队间隔），测完删除。
4. **逐像素一致性测试**：新柔光路径与旧静态 `viewportTop` 路径分别录 `Picture` → `toImage` → `rawRgba` 字节比对（见 `test/shelf_lamp_painter_test.dart`）。

### 1.3 micro-bench 结果（旧 lib → 新 lib，同进程）

| 场景（测试引擎） | 改动前 | 改动后 | 倍数 | 说明 |
|---|---:|---:|---:|---|
| `parseSpineTitle` 4000 次（20 个书名 × 200 轮） | 144.2 ms | 1.6 ms | **87.7×** | 纯函数 memo 命中 Map |
| `parseSpineTitle` 300 个**冷门**书名（必然 miss） | 5.0 ms | 5.3 ms | 0.94× | 解析逻辑一行没动；miss 多一次 Map 写入，冷路径基本无回归 |
| `shelfSpineWidth` 60 本 × 500 轮 | 607.7 ms | 22.7 ms | **26.7×** | 原来每次都 parse + 取字素算短标签 |
| `shelfBaseColor` 60 本 × 500 轮 | 524.4 ms | 2.6 ms | **204.9×** | 原来每次都 parse |
| 按书名排序 60 本 × 30 轮 | 443.5 ms | 11.9 ms | **37.2×** | 排序比较器里的 parse 全部命中 |
| `SpinePainter.paint` 20 本 × 30 轮（录 Picture，不栅格化） | 172.8 ms | 89.5 ms | **1.9×** | 单次 paint 由 ~0.29ms 降到 ~0.15ms（测试引擎）；渐变/字形/布纹等绘制本身没动 |

> 解读：这些是「重复解析」被省下来的量。真实设备上绘制占比更高，`SpinePainter.paint` 的 1.9× 不会等比例放大，但书架每次 build / 每次排序 / 每次抽书动画每帧都少 parse 一遍是确定的。

**启动探针（测试引擎，demo 6 本书）**：

| 项目 | 耗时 | 备注 |
|---|---:|---|
| `BookSceneTextures.create` ×4 | 196 ms | 每本 3 张 560×800 `toImage`（封面 / 扉页 / 环衬）；demo 无封面书走 `CoverDesign.paintDefault` |
| `CoverBakeCache.ensure` ×6（200×294@2） | 374 ms | 含 6×40ms 排队间隔；6 张全部成功 → 纯渲染约 130ms（~22ms/张）。**真机封面按视口缩放（宽高更大、DPR 2–2.5）会更贵**；`_prewarmSceneTextures` 之外首屏每本可见书都会排一张 |

**重绘计数（scroll）**：

| 场景 | 修复前 | 修复后 |
|---|---:|---:|
| 500×620 视口、6 本一排，向下滚 90px（`tester.drag` + `pumpAndSettle`）后 `SpinePainter.paint` 累计次数 | 6 → **12**（多 6 次 = 整排每本重画 1 次） | 6 → **6**（0 次额外） |
| 同一次滚动，`ShelfLampPainter.paint` 累计次数 | 增加（柔光跟随） | 增加（柔光跟随，经 painter 监听 `ScrollController` 直接重画，不重建 widget） |

这个「修复前 6→12」是实际跑 `test/shelf_repaint_test.dart` 在旧代码上失败时打印的 `Expected: <6> Actual: <12>`；修复后同一测试通过。注意 `tester.drag` 只触发了一帧重排，**读者连续滑动时每帧都会多这 6 次**，所以真实滚动掉帧会比这个数字严重得多。

---

## 2. 已实施的改动（实际落盘）

全部是**结构性/缓存性**改动：不改任何布局、颜色、字号、动画时序、交互与文案。逐条说明「为什么不会变视觉/行为」与残余风险。

### 2.1 `lib/shelf/bookshelf.dart`

| 位置 | 改动 | 为什么安全 / 风险 |
|---|---|---|
| L164–178 | 每本 `BookSpineTile` 外面包一层 `RepaintBoundary`（原来只有 ListView 默认的「整排」边界） | 不改布局尺寸/命中区域/GlobalKey 位置（`BookSpineTile` 的 key 仍在 tile 上，`_spineBounds` 取到的仍是 tile 的 RenderBox）。只是让每本书拥有自己的图层：滚动/柔光重画/别本书动画都不再重画它。风险：每个书脊多一个图层的小内存开销（逻辑尺寸 ~30–60×200 dp，DPR2 下每张 ~0.1–0.2MB 量级；仅滚动中需要保留的可见书）。 |
| L914–920 | `_Bookend` 也包 `RepaintBoundary` | 同排柔光重画时黄铜书立不再跟着重画（约 10 次绘制）。 |
| L277–296 | `_RowLamp` 去掉 `AnimatedBuilder(animation: controller)`，改为 `CustomPaint(painter: ShelfLampPainter(..., scrollController: controller, contentTop: contentTop))` | 柔光仍每帧重画（由 painter 的 `repaint: controller` 触发），但滚动时不再每帧重建每排的 `ClipRect`/`CustomPaint` widget、不再 `setState` 式地走 build。**像素级一致**：`test/shelf_lamp_painter_test.dart` 比对旧算法（`viewportTop = contentTop - offset`）与新算法的 `rawRgba` 字节完全相同（含滚动前后两个位置）。 |
| L436 | `late final Listenable _motion = Listenable.merge([_pull, _landing]);`，`AnimatedBuilder(animation: _motion)` | 原来每次 build 都新建 merged listenable；现在只建一次。行为（监听两段动画）完全一致。 |
| L789–880 | `BookCoverView` 去掉 `ValueListenableBuilder<int>(valueListenable: CoverBakeCache.revision, ...)`，每次 build 直接 `peek` 一次（`_buildLive` 在 L855） | 烘焙完成后，正在抽出的书（`BookSpineTile` 每帧重建）下一次 build 就会切到烘焙贴图；静止时封面侧对读者不可见，本来就不需要因烘焙完成而重建。这正是去掉「每烘好一张、全树封面控件重建一次」的关键。风险：极端情况下如果你只构建一次 `BookCoverView(rotation: 1)` 且之后永不重建，烘焙完成后会继续走实时绘制（`_buildLive`）——外观由同一套 `CoverDesign` 画出，一致；`BookOpenTransition` 的 `cover` 每帧随路由动画重建，不受影响。 |

### 2.2 `lib/shelf/spine_painter.dart`

- `ShelfLampPainter` 新增可选 `scrollController` + `contentTop`（L1360–1362、L1385–1394）；构造时 `super(repaint: scrollController)`；`paint` 里 `viewportTop = _currentViewportTop`（`contentTop - controller.offset`）；`shouldRepaint` 比较这两个新字段（L1450–1458）。
- 保留原有 `viewportTop` 静态路径：现有测试/静态调用完全兼容。新路径的 offset 取值与旧 `_RowLamp` 的 `controller.hasClients ? controller.offset : 0.0` 完全一样。
- **未改** `SpinePainter` / `WoodShelfPainter` / `ShelfBasePainter` / `LibraryBackdropPainter` / `ClothOverlayPainter` 的任何绘制指令、颜色、渐变、随机种子（→ 输出不变）。

### 2.3 `lib/shelf/spine_title.dart`

- `parseSpineTitle`（L498–518）：改为先查 `_spineTitleCache`（`Map<String, SpineTitle>`，上限 512，超限整表清空）；未命中走原 `_parseSpineTitle`（原函数体原样改私有，L520 起）。**纯函数**（只依赖入参字符串），`SpineTitle` 不可变，返回缓存实例对调用方透明。
- `SpineTitle.spineLabel`（L43–53）：按 `(SpineTitle, maxChars)` 查 `_spineLabelCache`（上限 1024，超限清空）；原逻辑挪到 `_computeSpineLabel`（L55 起）原样保留。`SpineTitle` 已有值相等/hashCode（L68）。
- 没有改任何解析规则、正则、优先级（现有 `spine_title_test` / `spine_part_rule_test` 全过）。

### 2.4 `lib/theme/shelf_theme.dart`

- 新增 `operator ==` / `hashCode`（L140–190）：比较全部 21 个视觉参数 + `listEquals(palette)`。`scaled(k)` 结果与原实例、不同 `k` 的实例不再相等；相同 `k` 的两次 `scaled` 相等。
- 影响：`WoodShelfPainter.shouldRepaint`（`old.shelfTheme != shelfTheme`）、`SpinePainter.shouldRepaint`、`ShelfLampPainter`、`ShelfBasePainter`、`_BookendPainter`、`LibraryBackdropPainter` 在「参数没变、只是新实例」时正确返回 false。**真正改了参数（如未来主题切换）仍不等 → 仍重画**。未给 `BookTheme` 加相等（`ThemeData` 也要用它的 `==`，影响面大，留给后续）。

### 2.5 `lib/shelf/cover_bake.dart`

- `_skipped`（L245）：缓存已满（`_images.length >= _maxBaked`）时，把该 key 记下；`ensure` 一开始就短路（L313、L317–322），烘焙完成时若已满也记下（L333）。**修复「缓存满后每次 build 都重新烘一张再丢弃」的空转**。
- `_maxDecodedCovers = 24`（L258）+ `_decodeCover` 里按插入顺序淘汰最旧并 `dispose()`（L480–483）。烘焙队列是串行的，`_render` 只在当次同步 `drawImageRect` 用解码图，淘汰时不存在在途使用。**未改** `_maxBaked = 72` 与烘焙 key/画面内容。
- 未改 `ensureSpine/peekSpine/_spines`（当前 `_BakedSpine` 已不再使用；属死代码，保留以免外部引用，无运行开销）。

### 2.6 `lib/features/library/library_screen.dart`

- `build` 里新增 `visibleById` map（L631–634），替换 `recentBooks.isEmpty ? null : visible.firstWhere(...)`、`deckItems` 的逐本 `visible.firstWhere`、`visible.any(...)`（L634–635、L644、L650）：O(n²) → O(n)。不改变顺序/内容（id 唯一）。其余两处 `sortShelfBooks` 逻辑没动（现在便宜了）。

### 2.7 横屏自适应（1.0 前读者新报「横屏模式比例有问题」，作者安排）

**现象（作者在 Android 模拟器 2400×1080 ≈ 914×411dp 复现）**：书架页 header + 续读大卡 + 排序行占掉大部分高度，书架区只剩一条缝、书脊被底边切掉；阅读页双页正常。

**做法**：`MediaQuery.sizeOf(context)` 判 `width > height * 1.2` → 紧凑横屏；竖屏（390×844 等）所有参数保持原值（compact=false 时每个三元表达式都回原值）。**没有改 Bookshelf 自己的缩放/排版，也没有改开书动画、手势、菜单。**

- `lib/features/library/reading_deck.dart`
  - 新增 `compact`（默认 false）：卡高 112→60、露边 6→3、**总高 124→66dp**；封面 50×70→32×46；内边距 12/11/12/10→10/4/10/4；字号 标签 10.5→9.5、书名 16→14、作者/状态 11→10、章节/计数 10→9.5/9；隐藏底部「接着上次读到的地方」提示行（与进度/章节信息重复）。
  - **保留**：「继续阅读 / 最近加入」标签、书名、章节标签（第 N 章 / N 章）、作者 · 已读 xx% / N 章 · 未读、进度条、`coverKey`（开书动画起点）、预热层、点按打开、上下滑动切换多本（拖拽距离/位移按 `_cardHeight` 折算，240ms 动画/阈值逻辑不变）；`didUpdateWidget` 在 compact 变化时打断滑动并归零。
- `lib/features/library/library_screen.dart`
  - 顶栏：padding 20,12,8,4 → 16,0,4,0；标题 22→17.5（letterSpacing 2.2→1.8）；编辑图标 15→13；两个 IconButton 用 36×36（`_compactIconButtonStyle`，icon 24→20），tooltip/回调不变。
  - 搜索框：padding 20,6,20,8 → 16,2,16,4；内容 padding 垂直 12→8。横屏开搜索时暂隐续读卡（给搜索框 + 过滤结果留整排书架高度）。
  - 续读卡：外 padding 20,6,20,8 → 16,0,16,0；传 `compact: compact`。
  - 排序行：「全部书籍 · N」+「按X排序 ▾」仍是同一行；padding 20,4,14,2 → 16,0,6,0；字号 12.5→11.5（`height:1.0`）；菜单 child padding 8 → 水平 6/垂直 2。排序菜单/选项/回调不变。
  - `showDeck`：横屏且安全区可用高度（`size.height - MediaQuery.paddingOf(context).vertical`）< 334dp、或正在搜索 → 先收起续读卡；书架/搜索/导入/排序都在、点书脊照样开书（不丢功能，只少一个快捷入口）。914×411 手势导航（安全区≈363）与 900×420 / 1200×540 在阈值之上，**会显示紧凑续读卡**；914×411 + 三键导航（安全区 339）也显示；更矮（如底部导航 72 → 315）则收起保整排。
  - 导入：横屏紧凑时书架只有一排高，右下角 50dp 的悬浮「导入书籍」会压住书脊 → 横屏改为顶栏的 `+` 图标按钮（tooltip「导入书籍」，导入中显示 16dp 进度圈，36×36），`_import`/`_importing`/导入后入架与提示逻辑不变；**竖屏仍保留原来的右下悬浮胶囊**（`showFab && !compact`）。测试断言：900×420 有 `byTooltip('导入书籍')` 且无胶囊文案；390×844 仍有胶囊。
  - 未改：空书架、整理、排序菜单、搜索、开书逻辑、FAB 的视觉（竖屏）。
- 验证（`test/library_landscape_test.dart` 新增 5 条 + `test/reading_deck_test.dart` 新增 compact 1 条，全部通过）：
  - **900×420**：无 overflow；续读卡高 66；标题 17.5；`Bookshelf` 高 ≥ 最低一排 (200+40+14)×0.85 = **215.9dp**；`shelf-row-0` 与 `BookSpineTile` 底边都在 ListView 视口内（完整露出、不被切）。
  - **1200×540**：同上（书架更高）。
  - **390×844（竖屏）**：续读卡仍 124、标题 22、整排完整、无 overflow（竖屏回归）。
  - **914×411 + 安全区**：安全区 339 → 紧凑续读卡 66 仍显示且整排完整；安全区 315 → 续读卡收起、书架整排仍完整。
  - 常量核对：最低一排 215.9dp；420 测试视口预算（36+66+16+215.9≈334）< 420。
  - compact 续读卡：总高 66、标签/书名/章节/「已读 40%」仍在、点按打开 + 上滑/下切换仍正确。
- 风险：横屏字号/封面略小；极矮窗口（安全区 < ~269dp，如分屏）物理上放不下最低一排，仍会截断（不在本次目标内）。**未在真机上验证**——作者的模拟器截图是最终验收；逻辑已在 914×411+安全区 的 widget 测试中覆盖。

### 2.8 新增测试（15 条，均通过）

| 文件 | 用例 |
|---|---|
| `test/shelf_repaint_test.dart` | ① 滚动不重画书脊（修复前实测 6→12，修复后 6→6）；② 柔光仍跟随滚动重画；③ 滚动前后图层数量基本稳定 |
| `test/shelf_lamp_painter_test.dart` | ① 新（controller 驱动）与旧（静态 viewportTop）柔光逐像素一致，滚动后也一致且确实变化；② `ShelfTheme` 值相等/哈希/`shouldRepaint` 行为 |
| `test/spine_title_cache_test.dart` | ① 重复解析返回同一实例、短标签一致；② 按 `maxChars` 区分；③ 解析 700 个不同书名（越过 512 上限清表）后旧书名仍正确；④ 缓存后宽度/底色行为不变 |
| `test/library_landscape_test.dart`（新） | 900×420 / 1200×540 / 390×844 / 914×411+安全区（显示/收起续读卡两种）/ 最低一排常量；无 overflow、整排完整、字号与续读卡高度 |
| `test/reading_deck_test.dart`（+1） | 紧凑续读卡 66dp、关键信息仍在、点按 + 上/下滑切换照旧 |

---

## 3. Findings 详表

> 行号是**改动后**的当前行号。P0 = 已修且验证；P1 = 真实存在、本次未改（给出建议）；P2 = 观察/低优先。

### P0（已修复，见 §2）

#### F-01 滚动时整排书脊被连带重画（书架滚动首要热路径）
- **位置（修复前）**：`lib/shelf/bookshelf.dart` 的 `_RowLamp.build`（旧 `AnimatedBuilder`）+ 行内 `BookSpineTile` 无自己的 RepaintBoundary；`lib/shelf/spine_painter.dart:1351` 起 `ShelfLampPainter`。
- **为什么耗**：书架 `ListView.builder` 的每个 item（一排）只有默认的 item RepaintBoundary；一排 = 木柜（已有边界）+ 柔光 + 全部书脊。柔光固定在视口上，滚动时每帧都要重画 → item 边界每帧重录 → 没有独立边界的书脊全部重走 `SpinePainter.paint`：每本约 45+ 个 Paint（含布纹 `ImageShader`、暖光/圆背/书头布/书脚/饰线/丝带等 10+ 个渐变）、18 条磨损线、逐字字形绘制。20 本一排时是「每帧 × 20」。
- **影响**：滚动掉帧、发热；`debugOnProfilePaint` 实测见 §1.3。
- **修复**：每本书独立 `RepaintBoundary`；柔光改 painter 监听 controller（不再重建 widget）。**验证**：`shelf_repaint_test.dart`、`shelf_lamp_painter_test.dart`。
- **风险**：多出每本书一个图层的内存（见 §2.1）；无视觉变化。

#### F-02 书脊解析每 build / 每 paint / 每次排序重复
- **位置**：`lib/shelf/spine_title.dart:498`（旧 `parseSpineTitle` 直接解析）、`43`（`spineLabel`）、`918/924`（`shelfBaseColor`/`shelfSpineWidth`）；调用点 `lib/shelf/spine_painter.dart:250`（每次 paint）、`609`（每次 paint 取短标签）、`lib/shelf/bookshelf.dart:656`（每个 tile build）、`lib/shelf/bookshelf.dart:74–76`（整架 build）、`lib/library/shelf_order.dart:30`（排序比较器）。
- **为什么耗**：每次 parse 要跑 20+ 个正则、多轮 `replaceAll`、`characters` 遍历。书架每次 build 每本书至少 parse 2–3 次，排序 O(n log n) 次比较每次 parse 2 次；`SpinePainter.paint` 里还要再 parse + 取短标签。
- **影响**：build/排序 CPU、GC；滚动修好后，开书动画每帧的 `SpinePainter.paint` 里解析占比也显著。
- **修复**：`parseSpineTitle` 与 `spineLabel` 纯函数内存化（有上限、可清空）。**验证**：`spine_title_cache_test.dart` + 既有 `spine_title_test.dart`/`spine_part_rule_test.dart`；§1.3 数字。
- **风险**：缓存 512 条 `SpineTitle` + 1024 条 label 字符串（几百 KB 以内）。纯函数，无失效问题；书库远小于 512。

#### F-03 封面烘焙 revision 引发的全局重建 + 缓存满后的无限重烘
- **位置（修复前）**：`lib/shelf/bookshelf.dart` `BookCoverView.build` 的 `ValueListenableBuilder(CoverBakeCache.revision)`；`lib/shelf/cover_bake.dart:302` `ensure`。
- **为什么耗**：每次烘焙完成 `revision.value++` → 树上**所有** `BookCoverView` 重建（含静止、封面不可见的书）；每本重建都要 `ensure` + `peek` 各算一次 key。更糟的是 `_images.length >= _maxBaked(72)` 后：`ensure` 仍会排队、录制整张封面、然后丢弃（`else { image.dispose(); }`），且不记状态——书多（>72 或视口尺寸变过几次导致 key 增多）时，每次父级 rebuild 都会重新触发。
- **影响**：启动后/交互时的持续 CPU 空转（发热、耗电），以及无效的 `toImage` 内存峰值。
- **修复**：去掉全局 revision 监听（抽书动画每帧重建，`peek` 即可无缝切换）；`_skipped` 短路满缓存 key。**验证**：`cover_art_test.dart` 烘焙缓存组、`widget_test.dart`、`book_open_transition_test.dart` 全过。
- **风险**：见 §2.1 最后一条（极端静态 `rotation:1` 不重建场景会走实时绘制，外观一致）。

#### F-04 `ShelfTheme` 无值相等 → 每次 setState 重画整柜
- **位置**：`lib/theme/shelf_theme.dart:102` `scaled()` 每次 new；`lib/shelf/spine_painter.dart:828/1339/1450/1557/1662` 等 `shouldRepaint` 用 `!=`。
- **为什么耗**：`Bookshelf.build` 每次用 `shelfTheme.scaled(k)` 生成新实例 → 所有 painter 判「主题变了」。`LibraryScreen` 每次 `setState`（搜索防抖、开书锁、排序、整理、导入…）都触发：整面木柜（每排 `WoodShelfPainter` 约 100+ 次绘制含 2 张纹理采样）、所有书脊、书挡、底座、墙面全部重画。
- **修复**：`ShelfTheme` 值相等（含 palette）。**验证**：`shelf_lamp_painter_test.dart` 第二条 + `widget_test.dart`。
- **风险**：低。`ShelfTheme` 未用作 Map key；改参数仍能触发重绘。

### P1（未改，后续处理）

#### F-05 启动预热 + 封面烘焙的一次性 CPU 峰值
- **位置**：`lib/features/library/library_screen.dart:245` `_prewarmSceneTextures`（最多 4 本 `BookSceneTextures.warm`，每本之间 80ms；`ShaderWarmup` 还会 acquire 最近一本，L789/L904）、`:285` `_prewarmReaderLayout`（对最近读章节 `paginateCooperatively`，每 4ms 让出一次）、`:248` `_prewarmShelfAudio()`（6 个播放器 × 110ms 间隔）、`lib/render/book_scene_renderer.dart:192` `_create`（每本 3 张 560×800 `toImage`：封面/扉页/环衬，封面还会解码一次）、`lib/shelf/cover_bake.dart:302`（首屏可见行每本排队一张，40ms 间隔）。
- **实测**：§1.3 启动探针（测试引擎：4 本 3D 纹理 196ms；6 张 200×294@2 封面 374ms 含 240ms 间隔）。
- **影响**：启动后 ~0.5–2s 主线程持续繁忙 → 首屏交互与预热抢帧、发热、耗电。**这是为了保证「第一次开书不卡」的刻意投入**；在低端机上可能反而让「刚进书架就想点书」的第一次点击掉帧。
- **建议（不直接改，需产品取舍）**：
  1. 预热数量 4 → 2（或按「最近读 + 排序最前」只留 2 本），其余开书时 `BookOpenTransition` 已有兜底（先平面封面上、纹理异步替换）。
  2. 把 `_prewarmReaderLayout` 放到 `BookSceneTextures` 预热之后（现在已是最后一步），并考虑只在 `SchedulerBinding.instance.schedulerPhase == idle` 或首屏交互静默 1.5s 后才开始（读者已开始滚动/点书时暂停预热）。
  3. 首屏封面烘焙只对「前 2 排」做，`cacheExtent` 内的行不排（当前 ListView 默认 cacheExtent 250 会让预构建行也 `ensure`）。
  4. 冷启动 profiler 上若 `BookSceneTextures._create` 占比高：无封面书不必每次 `toImage` 3 张 560×800（可按需降低尺寸，但会改观感，需验收）。
- **风险**：降低/延后预热会让「首开某本书」多几十到几百 ms 解码。**未改**。

#### F-06 reader：≤16000 字的章节在 `build` 里同步分页
- **位置**：`lib/features/reader/reader_screen.dart:523–618` `_ensureLayout`：`_chapter.content.length > 16000` 才走协作分页（L529）；否则在 `LayoutBuilder.builder` → `build` 中直接 `ref.read(layoutServiceProvider).paginate(...)`（L581）。`_rebuildLayers`（L617）对相邻章节短章也一样同步 `paginate`（L664，阈值 L652）。
- **为什么耗**：分页是 TextPainter/字素逐个测量，几千到一万六字的章节可在主线程吃几到几十 ms；这一调用发生在「阅读页被挂载」的 build 里——恰是开书动画中段（`.46` 起预先挂载）或切章那帧。
- **影响**：首次打开未被预热过的书 / 切章 / 改字号时单帧卡顿（容易表现为「开书卡一下」）。
- **建议**：把阈值降到 ~2000–4000 字，或**所有**未命中缓存的章节都走 `paginateCooperatively`（build 里只查 cache；未命中时像现在长章节一样显示 spinner / 用占位，等 post-frame 协作分页完再 setState）。预热 `_prewarmReaderLayout` 已用同一套尺寸/主题 key，命中会很快；可把「最近读」提前到开书动画前完成。相邻章节的 `adjacent()` 同理。
- **风险**：改为协作分页后首次进入有一两帧占位（当前长章节已如此）；需确认 `_signature`/`_pageIndex` 恢复逻辑不跳页。**未改**（reader 不在本任务写范围）。

#### F-07 翻页绘制每帧分配（`PageTurnPainter` / `SpreadPagePainter` / `LeafFold`）
- **位置**：`lib/render/page_turn_painter.dart:89–314`：每帧 `quad`、`folded.map(toFold).toList()`、`flat`、`mirroredPoly`、`folded.map(fold.reflect).toList()`（Spread）、`_backPath`/`_foldEdgePath` 的 `Path`、五六个 `Paint()..shader = ui.Gradient.linear(...)`（含 2–3 个颜色列表）；`LeafFold.calculate`（`lib/render/leaf_fold.dart:13`）每帧 new `vertices` 列表与两次 `clip` 列表；`Path()..addPolygon(flat.map(toScreen).toList())`（L182–185）。
- **为什么耗**：翻页/拖动每帧执行，GC 抖动 + 每个渐变创建 shader 对象。`PageTurnPainter` 用 `repaint: view` 直接触发 `paint`（不经 build），这是对的；但 `paint` 内分配仍多。
- **建议**：优先做**可缓存**的：`theme.shadowTint.withValues(...)` 的颜色与渐变的 stop 常量；把不随帧变的 `Paint`（高光、厚度描边、黑色细线）提到 painter 字段/静态；`quad` 的 4 个角点 `toFold` 结果只依赖 A/F；`Path` 复用（`reset()`）可行但要注意每个 Path 的 `computeMetrics`/缓存。`LeafFold` 可复用 `Float64List`/固定长度 List。预计收益：中低端机每帧 0.1–0.5ms + 明显减少 GC。
- **风险**：翻页画面是像素敏感的；任何重排都要用现有 `reader_corners_test` / `reader_swipe_test` / `page_turn_physics_test` + 截图比对。**未改**。

#### F-08 `BookSceneRenderer` 每帧分配（开书/合书 1.15s/0.85s 动画）
- **位置**：`lib/render/book_scene_renderer.dart:444–573`：`faces` 7 条记录；`_area(cover)` 在同一次 `paint` 里算两遍（L502/L505）；`_area()` 与 `_path()` 各对 points `map(camera.project).toList()` 一次（同一面被投影两遍）；`depth()` 每次比较 `map().reduce()`；`_texture()` 每帧 `positions`（9×11=99）列表 + `ui.Vertices`（每帧 2 次）；每个封面/环衬面再 new 渐变 Paint。
- **为什么耗**：开书/合书动画每帧都会跑到，99 点投影 ×2 + 若干 Path/渐变；虽然 `BookSceneTextures` 已缓存 UV/索引/贴图，单帧分配仍不小。
- **建议**：`_area(cover)` 提成局部变量；`_area`/`_path` 一次投影复用；给 faces 记录加 `depth` 预计算再 `sort`；`positions` 用可复用 `List<Offset>`（`ui.Vertices` 需每帧新建，无法避免）；阴影/描边 Paint 复用。**未改**：该文件只被开合书动画使用，无现存像素基线测试，改动收益不如 F-07 确定，风险却是视觉敏感。

#### F-09 `CoverBakeCache` 内存：72 张烘焙 `ui.Image` 永不释放
- **位置**：`lib/shelf/cover_bake.dart:253` `_maxBaked = 72`；`_images` 只增不减（`peek` 必须同步返回，不能随便 dispose 仍被 `RawImage` 引用的图）。这些图不在 Flutter `imageCache` 里，`main.dart:11` 的 48MB 上限管不到。
- **量级**：烘焙尺寸 = `(width*pr).ceil() × (height*pr).ceil()`，`width = height*coverAspect`。shelf 的 k 最大 2.6（`bookshelf.dart:69`），DPR clamp 到 2.5（`bookshelf.dart:811`）：最坏 520×0.68=354 × 2.5 ≈ 885 × 1300 × 4B ≈ 4.6MB/张；72 张最坏 300MB+。常见手机 k≈1.5–2：约 1–2.5MB/张 → 72 张 70–180MB。加上 `BookSceneTextures`（最多 10 本 × 3 张 560×800 ≈ 5.4MB/本）。
- **建议**：把 `_maxBaked` 改成按**估算字节数**上限（如 32–48MB）+ 仅淘汰「当前没有任何 `BookCoverView` 显示」的条目（可在 `peek` 命中时记 `lastUsed`，淘汰前用 `RawImage` 的 `image` 是否还活着无法直接判断 → 保守做法是只在 App 切后台或离开书架页时清空并 dispose）；或按视口自适应（`_maxBaked = clamp(24, 72, 可见书数+4)`）。**未改**：任何在仍显示时 `dispose` 都会导致崩图/闪白，需要更细的生命周期设计；1.0 先提示风险，建议低内存机实测。

#### F-10 `PageTextLayer` 静态页定时 `toImage` 回读
- **位置**：`lib/render/page_text_layer.dart:97–127` `prepareRaster`；调度 `lib/features/reader/reader_screen.dart:383–402`（先等 1250ms，之后每 160ms 一层，`current/next/previous` 三层各一张，直到本轮全做）。
- **为什么耗**：注释自述浏览器里每张回读约 8–20ms；翻页后用 `drawTurningSheet` 画位图更便宜，但烘焙本身是周期性主线程尖峰（1250ms 后开始，每 160ms 一次）。若读者快速翻页，这些定时任务与交互重叠。
- **建议**：只在「页面静止 ≥ 1.5s」时烘焙（已有 1250ms，可加「最近有翻页/拖动则重新计时」）；`previous` 层可延后；或把 3 层错峰间隔调到 ≥ 250ms。**未改**（reader/render 交叉，且这是既定首开不卡方案）。

#### F-11 `FrameBudgetMonitor` 只降不升
- **位置**：`lib/perf/frame_budget.dart:31–53`；`lib/main.dart:30` 启动；`lib/debug/debug_flags.dart` `degradeLighting`。
- **现象**：任意连续 30 帧 `max(build, raster) > 18ms` 就把 `lightingTier` 降一档（full→reduced→off），此后**永不恢复**。开书动画/首次滚动/预热重叠很容易凑出 30 帧慢帧（0.5s）——之后整个会话都失去环境光影（读者会以为「光影没了」）。
- **建议**：只在 `ReaderScreen` 活跃（或最近 2s 内发生过翻页）时计入；阈值 30 → 60/90 帧，或按滑动窗口比例（如 100 帧里 >50% 慢）；提供「下次进入阅读器重置到 full」；`Main` 里 `_budget` 也没在 dispose 时 stop（`addTimingsCallback` 无移除；App 生命周期内无碍）。
- **影响**：不是卡顿源，但会**永久降低视觉档位**，易被当成 bug。**未改**（`lib/perf/` 不在本任务写范围，且这是产品策略）。

#### F-12 `BookSpineTile` 落位回弹每帧重建整棵 body（可选）
- **位置**：`lib/shelf/bookshelf.dart:668` 起的 `AnimatedBuilder`（`_buildBody` 在 L684，外层 `Transform` 在 L742）：`_landing`（460ms）每 tick 也重建 `_buildBody`（Stack/Transform/阴影/封面），尽管落位时只有外层 `Transform` 的矩阵在变（`pull=0/rot=0` 恒定）。
- **影响**：关书回架 460ms 的 build 开销（一本书的子树，非整排；且 spine 不重画）。中等。
- **建议**：拆成 `AnimatedBuilder(animation: _landing, child: <pull 的 AnimatedBuilder>)` 只重建外层 Transform；`_landing` 的 `Matrix4` 可缓存。需注意注释里「始终保留同一 Transform 包裹层」的 OverlayPortal 约束。**未改**：收益中等、结构敏感（有专门的 `book_open_transition_test` 覆盖归位与再次抽出）。

#### F-13 预热与封面解码有重复
- `BookSceneTextures._create` 对 `coverBytes` 解码到 ≤800×1100；`CoverBakeCache._render` 又对同一 `coverBytes` 解码到 ≤720 宽（各自的缓存：`BookSceneTextures` 按书缓存、`_decodedCovers` 按 `targetWidth`）。同一张封面启动时最多解码两次。建议共用一次解码结果或让 `CoverBake` 复用 `BookSceneTextures` 的封面 `ui.Image`。**未改**（跨模块、所有权不同）。

### P2（观察，低优先）

- **F-14 排序两次**：`library_screen.dart:622/628` 每次 build 调 `sortShelfBooks` 两次（读者顺序 + 最近顺序）。`_order == ShelfOrder.recent` 时 `recentBooks` 可复用为 `ordered` 的基础；现在 parse 已缓存，单次排序 11.9ms/30 轮 ≈ 0.4ms/60 本，收益小。**未改**。
- **F-15 `BookData.copyWith` 全量**：`library_screen.dart:866–867` 每次 build 为每本书建新对象（仅 `isLastOpened` 变）。可改为仅对真正变化的两本 `copyWith`、其余复用原实例（下游 `shouldRepaint` 现在按字段/值比较，行为不变，省一点分配）。**未改**。
- **F-16 `shelf_order.dart:18`** `sortShelfBooks` 每次建 `rank` map；调用次数少，可忽略。
- **F-17 死代码**：`PagePainter`（`lib/render/page_painter.dart`）、`CurvedPageRenderer`（`lib/render/curved_page_renderer.dart`）、`PageTextLayer.paintSilhouette`、`CoverBakeCache.ensureSpine/peekSpine`、`SpinePainter` 文件末尾的 `spineTitleParts`（被 `spine_title_test` 引用，保留）在 `lib/` 已无调用方。无运行开销；建议 1.0 后清理，避免误以为热路径。
- **F-18 音频**：`lib/audio/sound_bank.dart:123`（9 个播放器，110ms 间隔，阅读页进入 1.75s 后才开始 `_warmUpAudio`）、`lib/audio/shelf_sound_bank.dart:86`（6 个，书架空闲预热，经 `library_screen.dart:234` 的 post-frame 触发）。已分帧错峰，设计合理，未改。`lib/audio/ambience.dart:242` 淡入用 50ms `Timer.periodic` 共 50 次 `setVolume`，可改 100ms/25 次；量级小。
- **F-19 `main.dart:11`** `imageCache.maximumSizeBytes = 48 << 20` 只管 `ImageProvider`（`Image.memory/file`）；`ReadingDeck` 的 `Image.memory(cacheWidth: 150)` 受它管，`CoverBakeCache`/`BookSceneTextures` 的 `ui.Image` 不受（见 F-09）。
- **F-20 `debug/debug_panel.dart`** 调试面板只在 Debug 入口，无热路径影响。
- **F-21 书架 `TweenAnimationBuilder` 入场**（`library_screen.dart:671`）：460ms 的 `Opacity` 会让整棵书架进 `saveLayer` 重画——只在首屏一次，保留（也兼作预热）。

### 已由 作者 修复（记录在案）

#### F-22 `AmbientLightOverlay` 的时钟被 painter 捕获 → 环境光实际静止
- **位置**：`lib/lighting/ambient_light_overlay.dart`（修复前 `_onTick` 只 `_clock += ...; _repaint.value++`；`build` 里 `_LightPainter(clock: _clock, repaint: _repaint)`，`paint` 读构造时捕获的 `clock`）。
- **后果**：`CustomPainter(repaint:)` 触发的是**旧 painter 实例**的 `paint`，clock 不前进 → 太阳位置/色温不随时间变（只有别的 setState 才跳一下）。功能 bug，不是省电。
- **修复（作者）**：`_onTick` 到阈值时 `setState(() {})`，`_LightPainter.shouldRepaint` 加 `old.clock != clock`；正常速度刷新间隔 18s（`timeAcceleration > 1` 时每 tick 刷新），切后台不推进——同时是省电优化。**本审计未改此文件**。

---

## 4. 没改什么 & 为什么

| 没做的事 | 原因 |
|---|---|
| 重新启用「书脊离线烘焙贴图替换现场画」 | 0.2.6 已因此出过 Android 事故（约 1 秒后替换会丢「第X部」/卷号/丝带书签）；读者明确喜欢首帧现场画。本次用**每本书 RepaintBoundary**解决滚动重绘，不换画面来源。 |
| 把 `SpinePainter` 的静态结果录成 `ui.Picture`/`ui.Image` 缓存 | 文字/织纹/渐变已在 `_glyphCache`/TextureStore 缓存；`Picture` 重放仍需大量绘制指令，收益不确定；`Image` 会重新引入「贴图 vs 现场画」观感差异。风险 > 收益。 |
| 给旋转中的书脊再加一层内部 `RepaintBoundary`（3D 透视下复用位图） | 透视变换会重采样缓存的位图，抽书旋转期间可能比现场矢量略软（视觉风险）；目前每帧只剩 1 本 spine 的 paint（~0.15ms 测试引擎），先不做。 |
| 改 `WoodShelfPainter`/`SpinePainter`/`LibraryBackdropPainter` 的渐变层数、纹理采样、磨损线数量 | 任何减少都会改视觉；它们已在各自 RepaintBoundary 内，且 `ShelfTheme` 值相等后不再因父级 rebuild 误重画，剩余成本只在首帧/主题变化时付一次。 |
| 降低预热数量 / 烘焙数量 / 首屏预读 | 这是「首开不卡」的产品投入，牵涉体验；给出 F-05 建议由 作者 决策。 |
| 改 reader/**、audio/**、reader_preferences/settings、paper_finish、texture_store、assets、pubspec、版本号 | 不在本任务写范围 / 其他 agent 正在改；只在 §5 给建议。 |
| 给 `BookTheme` 加值相等 | `ThemeData` 的相等也依赖它，影响面大（动画/重建语义）；reader 已用 `pageThemeFingerprint` 解决自己的问题。 |
| 删除死代码（F-17） | 可能与测试/外部脚本引用冲突；1.0 前不动。 |
| 改 `FrameBudgetMonitor` / 分页阈值 / `PageTurnPainter` / `BookSceneRenderer` | 不在写范围（除 render 外）或风险大于收益；已写具体建议。 |

---

## 5. 给 作者的 reader 侧建议（按 收益/风险 排序）

1. **R1（最高优先）同步分页**：`reader_screen.dart:529` 的 `> 16000` 阈值降到 ~2000–4000，或所有未缓存章节都走 `paginateCooperatively`（build 里只读 cache，未命中先显示正在分页/占位，post-frame 协作分页完成后 setState）。`_rebuildLayers` 里 `adjacent()` 的同步 `paginate`（L652/L664）同样处理。**收益**：首次打开任意书/切章/改字号不再单帧卡住；**风险**：需要确认 `_signature`/`_pageIndex` 恢复与 `_layoutPending` 的分支（长章节已走这套，可复用）。
2. **R2 翻页每帧分配**（`page_turn_painter.dart`）：把不随帧变的 Paint/颜色/stop 常量提为 painter 字段或顶层 static；`Path` 复用 `reset()`；`quad.toFold`/`folded` 的中间列表尽量复用；`LeafFold.calculate` 避免每帧新 `vertices` 列表。**收益**：中低端机翻页每帧减 0.1–0.5ms + GC；**风险**：像素敏感，配 `reader_corners_test`/`reader_swipe_test`/肉眼截图。
3. **R3 `BookSceneRenderer` 每帧分配**：`_area(cover)` 重复算两次（L502/L505）；`_area`/`_path` 同一面投影两遍；`depth()` 的 `map/reduce`；faces 先算 depth 再 sort。**收益**：开/合书 1s 动画每帧少若干 Path/List 分配；**风险**：低（纯局部重构），但请配一次固定姿态 `toImage` 字节比对再合入。
4. **R4 静态页光栅预热**（`page_text_layer.dart:97` + `reader_screen.dart:383`）：在有拖动/翻页时重置 1250ms 计时；`previous` 层延后或去掉；间隔 160→220ms。**收益**：翻页后不再周期性 8–20ms 回读尖峰；**风险**：未烘焙的层翻页时多走一点矢量/位图回退（画面不变）。
5. **R5 内存**：`CoverBakeCache._maxBaked=72` 的 `ui.Image` 不受 `imageCache` 限制（最坏 300MB+）；建议按估算字节设上限、按视口自适应，或在离开书架/切后台时清理+重置 `_skipped`。`BookSceneTextures._maxCached=10`（约 50MB 级）可降到 6。**风险**：清理时机不当会崩图；需真机内存曲线。
6. **R6 预热**（F-05）：若真机首屏仍卡：预热 4→2 本、预热在读者交互（滚动/点书）时暂停、`cacheExtent` 内行不提前排封面烘焙。**风险**：首开某本书的多几十–几百 ms。
7. **R7 自适应降级**（F-11）：`FrameBudgetMonitor` 只在阅读页活跃时计数、阈值提高、下次进阅读器恢复 full；否则一次开书动画/滚动卡顿可能让环境光永久消失。
8. **R8 reader 图片**：`_decodeVisibleImages` 一次最多解 8 张、`target` 上限 1600×2400；`_images` 只保留当前/相邻三层的图，翻页后立刻 `dispose` 旧图再解码——连翻几页图多的书时解码与 dispose 抖动。可留最近 6–8 张的小 LRU。**收益**：图多的书翻页更稳；**风险**：内存 ↑（需设上限）。
9. **R9 音频**：`AmbienceMixer._ramp` 50ms×50 次 `setVolume` → 100ms×25 次（听感几乎无差，少 25 次平台通道调用）。其余（6 个书架播放器 110ms 间隔、9 个翻页播放器 1.75s 后预热、鸟鸣 9–26s）已合理。
10. **R10 reader `build` 里的 `TextStyle`/`pageThemeFingerprint` 字符串**：`reader_screen.dart:768` 每 build 拼一次 30+ 字段的指纹字符串（小），可缓存；`BookTheme.bodyStyle/titleStyle` 每次是 getter 新建 `TextStyle`（`page_text_layer` 的 `_painterFor` 只在首次 layout 用；`_rebuildLayers` 的 key 里 `theme.bodyStyle` 每次 toString 也新建）。量级小，暂不必动。

---

## 6. 验证记录

- **开工时基线**（改动前）：`flutter test` → **247 通过，1 跳过**；`flutter analyze lib` → **0 error / 0 warning**（91 info）。
- **收尾（最终一轮，含横屏改动；并行 agent 的改动都已合入）**：`flutter test --reporter compact` → **294 通过，1 跳过**，`EXIT=0`。比开工多 47 条：本任务新增 15 条（3 个性能/布局测试文件 + reading_deck compact 用例），其余是并行 agent 新增的 ambience / reader 测试。覆盖：`widget_test`（书架布局、点书抽出/打断、调试面板）、`book_open_transition_test`（开书交接/归位/再抽出）、`cover_art_test`（烘焙缓存）、`spine_title_test`/`spine_part_rule_test`/`spine_painter_test`、`library_landscape_test`、`reading_deck_test`、`reader_*` 全部、`ambience_scene_test`（他人新增）等。
- `flutter analyze lib test/library_landscape_test.dart test/reading_deck_test.dart test/shelf_repaint_test.dart test/shelf_lamp_painter_test.dart test/spine_title_cache_test.dart` → **0 error / 0 warning**；97 info（全部是既有 `package:flutter/material.dart` deprecated 提示、`prefer_const`、`curly_braces` 等风格提示，无新增 error/warning）。
- 新增测试单独跑：`shelf_repaint 3`、`shelf_lamp_painter 2`、`spine_title_cache 4`、`library_landscape 5`、`reading_deck 3`（含新增 compact 1 条）全部通过。
- 过程中曾因多个 agent 同时调用 flutter（共享 SDK 启动锁）导致命令排队/超时，不是测试失败；最终全量一次通过。临时 bench/probe 文件（依赖 `.tmp/perf_before` 快照）测完已删除。
- **没有做的事**：没有 build web/apk（作者负责）；没有真机 profile/帧时间/电量测量。

### 6.1 建议的真机验证（1.0 候选包，Android 中端机 + Chrome）

1. `flutter run --profile`，DevTools Performance：
   - 书架静止 10s（应几乎无帧/无 CPU）；
   - 连续上下滚动书架 10s（看 raster/build 是否 < 16ms；对比修复前包）；
   - 点书抽出 → 开书 → 翻 5 页（每页 2 种方式：点击/拖动）→ 返回书架。
2. DevTools Memory：书库 30–60 本、滚动全架后看 `ui.Image`/native 内存（重点验证 F-09：`CoverBakeCache` 72 张）。
3. `adb shell dumpsys batterystats` 或系统电池页：书架静置 5 分钟 vs 阅读页静置 5 分钟（环境光仍每 18s 一次 setState，鸟鸣定时器）。
4. 低端机把系统动画/开发者选项「不保留活动」打开复测首开。
5. 若可，临时把 `_prewarmSceneTextures` 预热数改 2 做 A/B，看首次开书与首屏滚动的差异（F-05 的取舍）。

---

## 7. 附：本次改动文件清单

| 文件 | 改动 |
|---|---|
| `lib/shelf/bookshelf.dart` | 每本书/书挡 RepaintBoundary；柔光改 painter 监听；`_motion` 复用；`BookCoverView` 去掉全局 revision 监听；类注释更新 |
| `lib/shelf/spine_painter.dart` | `ShelfLampPainter` 支持 `scrollController`/`contentTop` + `repaint`；`shouldRepaint` 补字段 |
| `lib/shelf/spine_title.dart` | `parseSpineTitle` / `spineLabel` 纯函数 memo |
| `lib/theme/shelf_theme.dart` | 值相等 / hashCode |
| `lib/shelf/cover_bake.dart` | `_skipped` 满缓存短路；`_decodedCovers` 上限 24 并释放 |
| `lib/features/library/library_screen.dart` | `visibleById` 索引替代 O(n²) 查找；横屏紧凑 chrome（标题/按钮/搜索/续读卡/排序行）与 `showDeck` 高度兜底 |
| `lib/features/library/reading_deck.dart` | 新增 `compact` 模式（卡高 112→60、总高 124→66、小封面、保留滑动切换）；竖屏默认不变 |
| `test/shelf_repaint_test.dart`（新） | 滚动不重画书脊 / 柔光仍跟随 / 图层数稳定 |
| `test/shelf_lamp_painter_test.dart`（新） | 新旧柔光路径逐像素一致；ShelfTheme 值相等 |
| `test/spine_title_cache_test.dart`（新） | 解析 / 短标签缓存透明性与上限 |
| `test/library_landscape_test.dart`（新） | 900×420 / 1200×540 / 390×844 / 914×411+安全区：无 overflow、整排完整、续读卡 66/124、标题 17.5/22 |
| `test/reading_deck_test.dart`（改） | 新增 compact 用例（66dp、信息仍在、点按 + 滑动切换照旧） |
| `docs/PERF_AUDIT_1.0.md`（新） | 本文件 |

**未改**（他人范围）：`lib/features/reader/**`、`lib/audio/**`、`lib/theme/paper_texture.dart`、`lib/render/paper_finish.dart`、`lib/render/texture_store.dart`、`lib/lighting/**`、`assets/**`、`pubspec.yaml`、版本号。`lib/render/**` 其余文件只读审计，未改。
