import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show ValueNotifier;
import 'package:flutter/services.dart' show rootBundle;

import '../theme/paper_texture.dart';

/// 质感贴图仓库。
///
/// 贴图只提供「不完美」的物理细节（纤维、木纹、织纹），
/// **颜色一律由 theme 决定** —— 所以采样时统一做两件事：
///   1. 去饱和：贴图自带的米色/棕红色不能把 theme 的颜色带偏；
///   2. 按均值归一化：贴图整体偏暗时不能把页面整体压暗。
///
/// 加载是异步的。贴图未就绪时 painter 应回退到程序化绘制，
/// 就绪后 [revision] 变化，外部据此重绘。
class TextureStore {
  TextureStore._();

  static ui.Image? paper;
  static ui.Image? wood;
  static ui.Image? cloth;

  /// 各贴图的灰度均值（0–1）。
  static double paperMean = 1.0;
  static double woodMean = 1.0;
  static double clothMean = 1.0;

  static final Map<PaperTexture, ui.Image> _papers = {};
  static final Map<PaperTexture, double> _paperMeans = {};

  /// 按质感取纸纹贴图；素面或贴图缺失返回 null（退回无纸纹的纯色纸）。
  static ui.Image? paperFor(PaperTexture texture) =>
      texture == PaperTexture.plain ? null : _papers[texture];

  static double paperMeanFor(PaperTexture texture) =>
      texture == PaperTexture.plain ? 1.0 : (_paperMeans[texture] ?? 1.0);

  /// 贴图就绪后自增，painter / widget 用它判断是否需要重绘。
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);

  static Future<void>? _loading;

  static bool get ready => paper != null && wood != null && cloth != null;

  /// 幂等加载：并发调用只会真正加载一次。
  static Future<void> ensure() => _loading ??= _load();

  static Future<void> _load() async {
    // 单张失败不应拖垮其余贴图；纸纹缺一张就回退到纯色纸。
    final paperTextures = [
      for (final t in PaperTexture.values)
        if (t.asset != null) t,
    ];
    final results = await Future.wait(<Future<_Loaded>>[
      for (final t in paperTextures) _loadOne(t.asset!),
      // 彩色大贴图以 WebP 打包（q90，体积约为原 PNG 的 1/9，肉眼无差）。
      _loadOne('assets/textures/wood_walnut.webp'),
      _loadOne('assets/textures/cloth_linen.webp'),
    ]);
    for (var i = 0; i < paperTextures.length; i++) {
      final loaded = results[i];
      if (loaded.image == null) continue;
      _papers[paperTextures[i]] = loaded.image!;
      _paperMeans[paperTextures[i]] = loaded.mean;
    }
    // fine 仍以静态字段暴露：环境光影叠加层沿用这一张。
    paper = _papers[PaperTexture.fine];
    paperMean = _paperMeans[PaperTexture.fine] ?? 1.0;
    wood = results[paperTextures.length].image;
    woodMean = results[paperTextures.length].mean;
    cloth = results[paperTextures.length + 1].image;
    clothMean = results[paperTextures.length + 1].mean;

    revision.value++;
  }

  static Future<_Loaded> _loadOne(String asset) async {
    try {
      final data = await rootBundle.load(asset);
      final codec = await ui.instantiateImageCodec(
        data.buffer.asUint8List(),
      );
      final frame = await codec.getNextFrame();
      return _Loaded(frame.image, await _meanLuma(frame.image));
    } catch (_) {
      // 贴图缺失或解码失败：返回 null，调用方回退到程序化绘制
      return const _Loaded(null, 1.0);
    }
  }

  /// 灰度均值（抽样计算，不必读全图）。
  static Future<double> _meanLuma(ui.Image image) async {
    final bytes = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bytes == null) return 1.0;

    final px = bytes.buffer.asUint8List();
    final w = image.width;
    final h = image.height;
    if (w <= 0 || h <= 0 || px.length < w * h * 4) return 1.0;

    // 每隔若干像素抽一个样本，目标约 256×256 个样本
    final stepX = math.max(1, w ~/ 256);
    final stepY = math.max(1, h ~/ 256);

    var sum = 0.0;
    var count = 0;
    for (var y = 0; y < h; y += stepY) {
      final row = y * w;
      for (var x = 0; x < w; x += stepX) {
        final i = (row + x) * 4;
        sum += (0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2]) / 255.0;
        count++;
      }
    }
    return count == 0 ? 1.0 : sum / count;
  }

  /// 去饱和 + 按均值归一化 + 强度压缩的颜色矩阵。
  ///
  /// 逐通道结果：`out = strength * (灰度 / mean) + (1 - strength)`，
  /// 即把贴图的明暗起伏按 [strength] 混入（strength = 0 → 纯白，等于不画）。
  ///
  /// 注意：`ColorFilter.matrix` 的平移列（第 5 个数）是 **0–255** 量纲，
  /// 不是 0–1 —— 写成 `1 - s` 等于什么都没加，贴图会被原样乘上去
  /// （实测整体暗了约 43%）。必须写 `(1 - s) * 255`。
  ///
  /// 均值接近 0（贴图全黑）时退化为单位矩阵，避免除零放大噪声。
  static ui.ColorFilter neutralFilter(double mean, {double strength = 1.0}) {
    final s = strength.clamp(0.0, 1.0);
    if (mean <= 0.02 || s <= 0.0) {
      return const ui.ColorFilter.mode(
        ui.Color(0xFFFFFFFF),
        ui.BlendMode.saturation,
      );
    }
    final k = s / mean;
    final b = (1.0 - s) * 255.0;
    return ui.ColorFilter.matrix(<double>[
      0.299 * k, 0.587 * k, 0.114 * k, 0, b, //
      0.299 * k, 0.587 * k, 0.114 * k, 0, b, //
      0.299 * k, 0.587 * k, 0.114 * k, 0, b, //
      0, 0, 0, 1, 0, //
    ]);
  }
}

class _Loaded {
  const _Loaded(this.image, this.mean);

  final ui.Image? image;
  final double mean;
}
