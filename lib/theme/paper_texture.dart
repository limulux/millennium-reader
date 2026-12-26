/// 纸面质感：只换纸纹贴图，不改变纸张颜色（颜色由 `PaperTone` 决定）。
///
/// 贴图素材来自 ambientCG（CC0 1.0 公共领域）或在其纸面上程序化合成，
/// 已转为灰度、缩到 512px 并把均值/对比度归一到同一档，以明暗纹理叠加到当前纸色上。
/// 贴图来源与处理见 `assets/textures/SOURCES.md`，重生成脚本见
/// `tools/make_paper_textures.py`。
///
/// 注意：枚举顺序是旧用户偏好的持久化索引（`texture.index`），
/// 1.0 新增的 6 种只能追加在末尾，绝不能调整前 6 项的顺序/索引。
enum PaperTexture {
  plain,
  fine,
  xuan,
  grain,
  ribbed,
  kraft,
  laid,
  cotton,
  linen,
  parchment,
  smooth,
  bamboo
}

extension PaperTextureInfo on PaperTexture {
  String get label => switch (this) {
        PaperTexture.plain => '素面',
        PaperTexture.fine => '细纸',
        PaperTexture.xuan => '宣纸',
        PaperTexture.grain => '粗纸',
        PaperTexture.ribbed => '罗纹',
        PaperTexture.kraft => '牛皮',
        PaperTexture.laid => '帘纹',
        PaperTexture.cotton => '棉纸',
        PaperTexture.linen => '亚麻',
        PaperTexture.parchment => '羊皮',
        PaperTexture.smooth => '道林',
        PaperTexture.bamboo => '竹纸',
      };

  /// 纸纹贴图资源；素面不加载贴图。
  String? get asset => switch (this) {
        PaperTexture.plain => null,
        PaperTexture.fine => 'assets/textures/paper_fiber.png',
        PaperTexture.xuan => 'assets/textures/paper_xuan.png',
        PaperTexture.grain => 'assets/textures/paper_grain.png',
        PaperTexture.ribbed => 'assets/textures/paper_ribbed.png',
        PaperTexture.kraft => 'assets/textures/paper_kraft.png',
        PaperTexture.laid => 'assets/textures/paper_laid.png',
        PaperTexture.cotton => 'assets/textures/paper_cotton.png',
        PaperTexture.linen => 'assets/textures/paper_linen.png',
        PaperTexture.parchment => 'assets/textures/paper_parchment.png',
        PaperTexture.smooth => 'assets/textures/paper_smooth.png',
        PaperTexture.bamboo => 'assets/textures/paper_bamboo.png',
      };

  /// 在 `BookTheme.fiberStrength` 基础上的强度倍率。
  /// 以「不抢正文」为准：纹理看得见，但不会让文字读起来费力。
  double get strengthScale => switch (this) {
        PaperTexture.plain => 0,
        PaperTexture.fine => 1,
        PaperTexture.xuan => .55,
        PaperTexture.grain => .95,
        PaperTexture.ribbed => .82,
        PaperTexture.kraft => .95,
        // 1.0 新增：帘纹/棉纸/亚麻/竹纸都以「不抢正文」为准；
        // 羊皮旧纸的斑驳可以稍强一点，道林纸几乎平（贴图本身对比度也很低）。
        PaperTexture.laid => .70,
        PaperTexture.cotton => .68,
        PaperTexture.linen => .74,
        PaperTexture.parchment => .90,
        PaperTexture.smooth => .62,
        PaperTexture.bamboo => .68,
      };

  /// 贴图在纸面上的平铺尺寸倍率（越大纹理越粗）。
  double get tileScale => switch (this) {
        PaperTexture.plain => .7,
        PaperTexture.fine => .7,
        PaperTexture.xuan => .7,
        PaperTexture.grain => .7,
        PaperTexture.ribbed => .55,
        PaperTexture.kraft => .72,
        // 1.0 新增：帘纹要细（.58）才看得出抄纸帘线；亚麻/羊皮稍大，棉纸团絮最大。
        PaperTexture.laid => .58,
        PaperTexture.cotton => .85,
        PaperTexture.linen => .82,
        PaperTexture.parchment => .88,
        PaperTexture.smooth => .72,
        PaperTexture.bamboo => .64,
      };
}
