import 'dart:math' as math;

/// 32 位乘法，Web（JS number）下也不丢精度。
///
/// Dart 在 VM 上是 64 位 int，在 Web 上是 double（安全整数 2^53）。
/// 直接 `a * b & 0xFFFFFFFF` 在 Web 上会因中间值超 2^53 而与 VM 结果不一致，
/// 导致「同一种子在 VM 和 Web 上算出的扰动不同」。这里拆成 16 位高低位相乘，
/// 中间值最大约 8.6e9，远低于 2^53，两端结果严格一致。
int mul32(int a, int b) {
  final ah = (a >>> 16) & 0xFFFF;
  final al = a & 0xFFFF;
  final bh = (b >>> 16) & 0xFFFF;
  final bl = b & 0xFFFF;
  final mid = ((ah * bl) + (al * bh)) & 0xFFFF;
  return ((mid << 16) + (al * bl)) & 0xFFFFFFFF;
}

/// murmur3 终混函数（32 位）。
int mix32(int x) {
  var h = x & 0xFFFFFFFF;
  h ^= h >>> 16;
  h = mul32(h, 0x85EBCA6B);
  h ^= h >>> 13;
  h = mul32(h, 0xC2B2AE35);
  h ^= h >>> 16;
  return h & 0xFFFFFFFF;
}

/// 无状态随机：给定 (seed, salt) 永远返回同一个值。
///
/// 为什么不用有状态 Random：重绘时如果随机源被重新推进，同一帧内的扰动会跳变，
/// 表现为「闪烁」。无状态哈希天然满足「重绘保持不变」，且可复现、可单测。
class SeededRng {
  const SeededRng(this.seed);

  final int seed;

  /// [0, 1) 均匀分布。
  double unit(int salt) => mix32(seed ^ mix32(salt)) / 4294967296.0;

  /// [-1, 1) 均匀分布。
  double signed(int salt) => unit(salt) * 2.0 - 1.0;

  /// 在 base 的 ±amplitude 比例内抖动：base * (1 ± amplitude)。
  double jitter(double base, double amplitude, int salt) =>
      base * (1.0 + signed(salt) * amplitude);

  int nextInt(int maxExclusive, int salt) =>
      (unit(salt) * maxExclusive).floor().clamp(0, maxExclusive - 1);

  /// 两个种子合成一个新的（用于「书 id + 页码 + 第几次翻页」这类复合键）。
  SeededRng combine(int other) => SeededRng(mix32(seed ^ mix32(other)));

  /// 便捷：角度制抖动（返回弧度）。
  double jitterDegrees(double baseDegrees, double amplitude, int salt) =>
      jitter(baseDegrees, amplitude, salt) * math.pi / 180.0;
}

/// 常用复合键：一次翻页的随机种子。
int turnSeed({
  required int bookId,
  required int pageIndex,
  required int turnCount,
}) =>
    mix32(mix32(bookId) ^ mix32(pageIndex * 31 + turnCount));

/// 纸纹/纤维等静态纹理的种子（不随翻页变化）。
int staticSeed(int bookId, int pageIndex) =>
    mix32(mix32(bookId) ^ mix32(pageIndex));

/// 调试用：均匀性检查。返回均值与 0.5 的偏差，越接近 0 分布越均匀。
double debugUniformity(int seed, int samples) {
  var sum = 0.0;
  for (var i = 0; i < samples; i++) {
    sum += SeededRng(seed).unit(i);
  }
  return ((sum / samples) - 0.5).abs();
}
