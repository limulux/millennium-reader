import 'package:flutter/scheduler.dart';

import '../debug/debug_flags.dart';

/// 帧预算监控：连续掉帧时把光影降一档。
///
/// 策略（对应性能预算「中端机翻页稳定 60fps」）：
///   - 单帧 > 18ms 记为掉帧
///   - 连续 30 帧掉帧 → 触发一次降级
///   - 只降不升，避免来回抖动造成视觉闪烁
class FrameBudgetMonitor {
  FrameBudgetMonitor({
    this.budgetMs = 18.0,
    this.consecutiveThreshold = 30,
  });

  final double budgetMs;
  final int consecutiveThreshold;

  int _consecutiveSlow = 0;
  bool _started = false;

  /// 最近一次统计的掉帧率（0..1），用于调试面板展示。
  double slowRatio = 0;
  int _windowFrames = 0;
  int _windowSlow = 0;

  void start(DebugFlagsNotifier flags) {
    if (_started) return;
    _started = true;
    SchedulerBinding.instance.addTimingsCallback((timings) {
      for (final timing in timings) {
        final buildMs = timing.buildDuration.inMicroseconds / 1000.0;
        final rasterMs = timing.rasterDuration.inMicroseconds / 1000.0;
        final cost = buildMs > rasterMs ? buildMs : rasterMs;
        _windowFrames++;
        if (cost > budgetMs) {
          _windowSlow++;
          _consecutiveSlow++;
        } else {
          _consecutiveSlow = 0;
        }
        if (_consecutiveSlow >= consecutiveThreshold) {
          _consecutiveSlow = 0;
          if (flags.autoDegradeEnabled) flags.degradeLighting();
        }
      }
      if (_windowFrames >= 120) {
        slowRatio = _windowSlow / _windowFrames;
        _windowFrames = 0;
        _windowSlow = 0;
      }
    });
  }
}
