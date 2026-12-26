# 质感贴图来源与处理（/assets/textures）

本目录的纸纹贴图只提供「灰度明暗」这一层物理细节：**颜色永远由 `BookTheme.paper`
（纸色/纸感）决定**，`PaperFinish` 用 `TextureStore.neutralFilter()` 按均值归一后
`BlendMode.multiply` 叠到纸面上。所以贴图本身不带颜色倾向，也不允许整张偏暗。

- 纸纹枚举与 `label / asset / strengthScale / tileScale`：`lib/theme/paper_texture.dart`
- 叠加逻辑：`lib/render/paper_finish.dart`、`lib/render/texture_store.dart`
- 1.0 新增 6 张的生成脚本：`tools/make_paper_textures.py`
- 观感预览脚本（离线复现 `PaperFinish` 叠加 + 正文）：`tools/preview_paper_textures.py`
  → 输出 `.tmp/paper_preview/`

---

## 许可

新增 6 张贴图使用的真实素材全部来自 **[ambientCG](https://ambientcg.com)**，
许可为 **[CC0 1.0 Universal（公共领域贡献）](https://ambientcg.com/license/)**：
可免费用于商业/非商业用途，无需署名。我们仍在此记录来源与处理，便于审计与复现。
（2026-12-25 已打开许可页确认：「All ambientCG assets are provided under the
Creative Commons CC0 1.0 Universal License.」）

下载的是各素材的 `1K-JPG` 包里的 `*_Color.jpg`（漫反射）与
`*_Displacement.jpg`（高度/凹凸）两张 1024×1024 灰度化前的原图：

| ambientCG ID | 页面 | 下载 | 用在哪些新纸纹 |
|---|---|---|---|
| Paper001 | <https://ambientcg.com/view?id=Paper001> | `https://ambientcg.com/get?file=Paper001_1K-JPG.zip` | 帘纹、棉纸、道林（细腻纸面颗粒） |
| Paper002 | <https://ambientcg.com/view?id=Paper002> | `https://ambientcg.com/get?file=Paper002_1K-JPG.zip` | 竹纸（真实纸纤维/杂点） |
| Paper006 | <https://ambientcg.com/view?id=Paper006> | `https://ambientcg.com/get?file=Paper006_1K-JPG.zip` | 羊皮/旧纸（旧纸底子） |
| Fabric036 | <https://ambientcg.com/view?id=Fabric036> | `https://ambientcg.com/get?file=Fabric036_1K-JPG.zip` | 亚麻（经纬织纹） |
| Leather023 | <https://ambientcg.com/view?id=Leather023> | `https://ambientcg.com/get?file=Leather023_1K-JPG.zip` | 羊皮/旧纸（皮面微孔） |
| Leather025 | <https://ambientcg.com/view?id=Leather025> | `https://ambientcg.com/get?file=Leather025_1K-JPG.zip` | 羊皮/旧纸（细腻羊皮面） |

> 素材压缩包只缓存在 `.tmp/paper_src/`（不随工程发布）。删除缓存后运行
> `python tools/make_paper_textures.py` 会自动重新下载；脚本里所有随机种子都是
> 固定的，同一环境下重复运行会得到一致的 PNG 像素。

---

## 1.0 新增的 6 种纸纹（枚举追加在末尾，index 6–11）

| 文件 | 枚举 | 设置页 label | 来源 | 统计（mean / std） | strengthScale | tileScale |
|---|---|---|---|---|---|---|
| `paper_laid.png` | `laid` | 帘纹 | Paper001 Displacement + 程序化帘纹/链线 | 0.565 / 0.160 | 0.70 | 0.58 |
| `paper_cotton.png` | `cotton` | 棉纸 | 程序化团絮 + 手绘短绒纤维 + Paper001 Displacement | 0.600 / 0.132 | 0.68 | 0.85 |
| `paper_linen.png` | `linen` | 亚麻 | Fabric036 Displacement/Color（中心裁 768→512）+ Paper001 + 程序化云 | 0.559 / 0.176 | 0.74 | 0.82 |
| `paper_parchment.png` | `parchment` | 羊皮 | Paper006 Color + Leather025 Color + Leather023 Displacement + 程序化云/水渍/狐斑 | 0.552 / 0.183 | 0.90 | 0.88 |
| `paper_smooth.png` | `smooth` | 道林 | Paper001 Displacement/Color + 程序化稀疏微小白点 | 0.575 / 0.066 | 0.62 | 0.72 |
| `paper_bamboo.png` | `bamboo` | 竹纸 | Paper002 Color + Paper001 Displacement + 程序化长纤维/淡帘纹/纸屑 | 0.575 / 0.167 | 0.68 | 0.64 |

六张全部是 **512×512、8bit 灰度（PNG color type 0，mode L）**，单张约 167–231 KB。

### 每张的设计与处理

所有新图都走同一套收尾：`convert("L")` → 缩到 512×512（LANCZOS）→ 把整张的
**均值 / 标准差**归一到上表目标（不是简单 min–max 拉伸；中间会按 ±3σ 截断离群值，
避免个别亮点/污点把整张对比压平）→ 8bit 灰度 PNG（`optimize=True`）。
旧 4 张 L 贴图是 `mean≈0.53–0.61 / std≈0.19–0.22`，新图沿用同一亮度档，
但用 `strengthScale` 和更低的 std（如道林 0.066）把"抢正文"的程度压下去。

- **laid 帘纹**：512 周期上画 4px 的横向来纹（帘纹）+ 64px 的纵向链线
  （中心略暗、两侧微亮，带 1.05–1.25px 的缓慢起伏与深浅不均），再叠 Paper001 的
  真实纸面细颗粒与低频厚薄云。频率都整除 512，`TileMode.mirror` 平铺无缝。
  `tileScale=0.58` 让线足够细，不会变成"罗纹"那种粗条。
- **cotton 棉纸**：无方向性的 fft 分形云（大团 + 中频团絮 tanh 压平）+
  210 根手绘弯曲短绒（浅/深约 2:1，柔焦 1.35px、10 段曲线）+ Paper001 细颗粒。
  低对比（std 0.132），观感软、团、绒，区别于"细纸"的真实纤维方向感。
- **linen 亚麻**：直接采用 Fabric036 的真实亚麻织纹。以 Displacement（经纬
  立体感）为主、Color（纱线明暗/轻微褶皱）为辅，中心裁 768 再缩 512 让经纬
  粗一点（在纸上约 2–3 逻辑像素一根）；只补 0.20 的纸面细颗粒 + 0.22 的
  缓慢厚薄，避免看起来完全是一块布。`tileScale=0.82`。
- **parchment 羊皮/旧纸**：底子是 Paper006 的真实旧纸（0.52）+ Leather025 的
  细腻羊皮面（0.30），叠两层 fft 云（0.78 大团 + 0.32 中频）、干缩皱的柔和波痕
  （`-abs(fft_noise)`，0.20）、Leather023 的皮面微孔（0.12），再减 8 处很淡的
  水渍（柔焦 2.4px 的椭圆叠片，0.18）与 42 个细小狐斑（0.22）。目的是
  "云状老化 + 微斑驳"，不是一块块深色污渍；`strengthScale=0.90` 是新增里
  最"有存在感"的一张，但仍低于旧牛皮/粗纸。
- **smooth 道林/胶版纸**：Paper001 的细腻纸面颗粒（0.72）+ 极淡的 Color 云
  （0.24/0.30）；std 只有 0.066（旧贴图约 0.2），再加 230 个 0.5–1.0px 的
  小亮点（高斯解析点，90% 是亮/10% 略暗，"微小白点"），整张几乎平。
  `strengthScale=0.62`，有效调制是全表最低，适合长期阅读。
- **bamboo 竹纸**：Paper002 的真实手工纸底（0.78，自带细纤维与杂点）+ 210 根
  偏横向的长纤维（0.40，48% 深/52% 浅，柔焦 0.85px）+ 很淡的 4px 帘纹
  （0.24，起伏 1.7px、无链线）+ 120 个深色纸屑（0.42）+ 纸面细颗粒/厚薄云。
  读作"粗中有细、有长纤维和纸屑"的手工竹纸，比棉纸更有筋、更粗粝。

**强度口径**（`fiberStrength` 默认 0.20）：
`有效对比 ≈ 0.20 × 0.8 × strengthScale × std / mean`。
新增六张的近似值：smooth 0.011 < cotton 0.024 < laid = bamboo 0.032
< linen 0.037 < parchment 0.048；旧六张里 kraft 0.058 / ribbed 0.054 /
grain 0.051，所以新增材质整体更克制，parchment 稍强但不抢正文。
（纯纸面时正文是 `ink` 颜色叠加在上层；贴图只在纸面上做乘性明暗。）

**重新生成**：

```powershell
# 如缓存已有 .tmp/paper_src 可加 --offline
python tools/make_paper_textures.py --offline --preview
# 加 --only laid,smooth 可只重生成某几张；--preview 只写 .tmp/paper_preview/
```

---

## 既有 6 种纸纹（0.1.x 起，本轮未改动）

旧 6 个枚举 `plain / fine / xuan / grain / ribbed / kraft` 的顺序与 index
**保持不变**（`texture` 偏好持久化的是 index，动顺序会让旧用户纸纹错位）。
文件时间戳/内容均未改动；以下来源为核对现行 ambientCG 素材后的记录：

| 文件 | 枚举 | label | 源素材（ambientCG CC0） | 说明 |
|---|---|---|---|---|
| （无贴图） | `plain` | 素面 | — | 不加纸纹，纯纸色 |
| `paper_fiber.png` | `fine` | 细纸 | 早期版本引入，ambientCG CC0（具体编号已不可考） | 1.0.5 起为 512×512 8bit 灰度 PNG、约 140KB（由原 1024×1024 RGB 版缩放并按亮度转灰度；着色器只取 R 通道、纸色由主题决定，观感一致）；是带细纤维的真实纸面扫描。它同时是全局环境光 `AmbientLightOverlay` 与 `TextureStore.paper` 沿用的贴图。 |
| `paper_xuan.png` | `xuan` | 宣纸 | Paper003 Color（起伏折痕），相关系数 0.996 | 512 灰度、全幅对比拉伸 |
| `paper_grain.png` | `grain` | 粗纸 | Paper002 Color（真实纸面纤维/杂点），相关系数 0.965 | 512 灰度、全幅对比拉伸 |
| `paper_ribbed.png` | `ribbed` | 罗纹 | Paper004 Color（粗横纹），相关系数 0.996 | 512 灰度、全幅对比拉伸 |
| `paper_kraft.png` | `kraft` | 牛皮 | Paper006 Color（牛皮纸），相关系数 0.991 | 512 灰度、全幅对比拉伸 |

> 旧 6 张的原始生成脚本/参数没有随工程保留（0.1.x 时期一次性处理），本轮只做了
> 来源核对，**没有**重写它们，避免既有观感漂移；上述相关系数是把现行 1K Color
> 灰度缩到 512 后与旧图直接计算的结果（xuan/grain/ribbed/kraft 四项确定性匹配）。
> `paper_fiber.png` 与现行 Paper001 对不上，故不硬填编号。

## 其他贴图（非纸纹，本轮未改动）

| 文件 | 用途 | 来源 |
|---|---|---|
| `wood_walnut.webp` | 书柜木纹（1024×1024 RGB，WebP q90 约 230KB；1.0.5 前为同名 PNG 约 2.1MB） | 早期版本引入，ambientCG CC0（具体编号未核对） |
| `cloth_linen.webp` | 书脊/封壳布面（1024×1024 RGB，WebP q90 约 380KB；1.0.5 前为同名 PNG 约 2.2MB） | 早期版本引入，ambientCG CC0（具体编号未核对） |

---

## 校验

`test/paper_texture_test.dart` 覆盖：枚举数量/旧 index 不变、新增顺序与 label 不重复、
每个 asset 存在且可被 Flutter 解码、新增六张必须 512×512 8bit 灰度 PNG、
均值/对比度区间与"有效调制不抢正文"、`SOURCES.md` 记录齐全、`TextureStore`
能按新枚举加载全部纸纹并取得均值。
