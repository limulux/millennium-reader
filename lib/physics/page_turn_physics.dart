import 'dart:math' as math;

/// 翻页阶段。
enum TurnPhase {
  /// 静止：progress == 0，页面平铺
  idle,

  /// 手指按住，progress 完全跟手
  dragging,

  /// 松手后弹簧驱动
  animating,
}

/// 翻页物理状态。不可变，渲染层只读。
class TurnState {
  const TurnState({
    required this.progress,
    required this.velocity,
    required this.phase,
    required this.direction,
    required this.target,
  });

  /// 0 = 平铺，1 = 完全翻过。允许瞬时越过边界（回弹）。
  final double progress;

  /// progress 的变化率（1/秒）。
  final double velocity;

  final TurnPhase phase;

  /// +1 = 下一页（右页向左翻），-1 = 上一页（左页向右翻）。
  final int direction;

  /// 动画的目标值（0 或 1）。
  final double target;

  static const TurnState idle = TurnState(
    progress: 0,
    velocity: 0,
    phase: TurnPhase.idle,
    direction: 1,
    target: 0,
  );

  bool get isBusy => phase != TurnPhase.idle;

  TurnState copyWith({
    double? progress,
    double? velocity,
    TurnPhase? phase,
    int? direction,
    double? target,
  }) =>
      TurnState(
        progress: progress ?? this.progress,
        velocity: velocity ?? this.velocity,
        phase: phase ?? this.phase,
        direction: direction ?? this.direction,
        target: target ?? this.target,
      );

  @override
  String toString() =>
      'TurnState(p=${progress.toStringAsFixed(3)}, v=${velocity.toStringAsFixed(2)}, $phase, dir=$direction, target=$target)';
}

/// 折页翻页物理。
///
/// 约束（项目原则 4）：这里没有 Tween、没有 Curves、没有任何线性插值。
/// 页面位置只由「速度 + 弹簧 + 阻尼 + 空气阻力 + 限位回弹」决定。
///
/// 零 Flutter 依赖：不 import dart:ui，也不 import package:flutter/*，
/// 因此可以脱离设备跑单元测试。
class PageTurnPhysics {
  PageTurnPhysics({
    this.minDuration = 0.25,
    this.maxDuration = 0.60,
    this.dampingRatio = 0.82,
    this.maxReleaseSpeed = 4.0,
    this.projectionTime = 0.12,
    this.settleError = 0.002,
    this.maxSpeed = 12.0,
  })  : assert(minDuration > 0 && maxDuration >= minDuration),
        assert(dampingRatio > 0 && dampingRatio < 1);

  /// 动画时长下限（秒）——快甩。
  final double minDuration;

  /// 动画时长上限（秒）——慢速松手。
  final double maxDuration;

  /// 阻尼比。0.82 属于欠阻尼，落定时有约 1% 的轻微过冲 = 纸张落定的回弹。
  final double dampingRatio;

  /// 归一化释放速度上限（progress/秒），用于映射时长。
  final double maxReleaseSpeed;

  /// 释放时按当前速度向前投影的时间，用于决定翻过去还是弹回。
  final double projectionTime;

  /// 判定「落定」的误差阈值。
  final double settleError;

  final double maxSpeed;

  TurnState _state = TurnState.idle;
  double _omega = 0;
  double _elapsed = 0;
  double _duration = 0;
  double _startProgress = 0;
  double _startVelocity = 0;
  double _dragVelocity = 0;

  TurnState get state => _state;

  /// 当前动画的时长（秒）。由释放速度决定，范围 [minDuration, maxDuration]。
  double get currentDuration => _duration;

  // ———————————————————— 交互入口 ————————————————————

  /// 手指按下。动画中途按下即打断：保留当前 progress，velocity 继承当前值，
  /// 不存在「残留状态」——这是可打断的全部秘密。
  void beginDrag(int direction) {
    _dragVelocity = _state.velocity;
    _state = _state.copyWith(
      phase: TurnPhase.dragging,
      direction: direction,
      target: _state.progress,
    );
  }

  /// 手指移动。[progress] 由手指位置换算而来，[dt] 为距上次更新的秒数。
  ///
  /// 拖动期间 progress **直接等于手指位置**（不做弹簧跟随），
  /// 这样才能满足「跟手无延迟」；松手后惯性才接管。
  void dragTo(double progress, double dt) {
    if (_state.phase != TurnPhase.dragging) return;
    final p = progress.clamp(0.0, 1.0);
    if (dt > 0) {
      final instant = (p - _state.progress) / dt;
      // 指数滑动平均，抹掉单帧抖动
      _dragVelocity = _dragVelocity * 0.6 + instant * 0.4;
    }
    _state = _state.copyWith(progress: p, velocity: _dragVelocity);
  }

  /// 松手：决定翻过去还是弹回。
  ///
  /// [commit] 不为 null 时直接采用调用方的判定（滑屏翻页只看方向与距离，
  /// 不看速度）；为 null 时退回旧的速度投影启发式（物理单测与外部调用）。
  void release({double? velocity, bool cancel = false, bool? commit}) {
    if (_state.phase != TurnPhase.dragging) return;
    final releaseVelocity = velocity ?? _state.velocity;
    final projected = _state.progress + releaseVelocity * projectionTime;
    final go = commit ??
        (_state.progress >= 0.35 ||
            (_state.progress >= 0.08 && projected >= 0.5));
    final target = !cancel && go ? 1.0 : 0.0;
    _beginAnimation(
      target: target,
      initialVelocity: releaseVelocity,
      direction: _state.direction,
    );
  }

  /// 点击翻页：直接给一个中等初速，走完整动画。
  void startTurn(int direction, {double speedFactor = 0.5}) {
    final v = speedFactor.clamp(0.0, 1.0) * maxReleaseSpeed;
    _state = TurnState(
      progress: 0,
      velocity: v,
      phase: TurnPhase.dragging,
      direction: direction,
      target: 1,
    );
    _beginAnimation(target: 1, initialVelocity: v, direction: direction);
  }

  /// 立即归位（退出阅读器、切换章节时用，避免残留半翻状态）。
  void cancel() {
    _state = TurnState.idle;
    _omega = 0;
    _elapsed = 0;
    _duration = 0;
    _dragVelocity = 0;
  }

  /// 加速当前动画（连续快速翻页时用来尽快让位给下一次）。
  void accelerate(double factor) {
    if (_state.phase != TurnPhase.animating || factor <= 0) return;
    final remaining = math.max(0.07, (_duration - _elapsed) / factor);
    _startProgress = _state.progress;
    _startVelocity = _state.velocity;
    _duration = remaining;
    _elapsed = 0;
    _omega = math.log(1 / settleError) / (dampingRatio * _duration);
  }

  /// Analytic damped spring, independent of frame rate and skipped frames.
  TurnState step(double dt) {
    if (_state.phase != TurnPhase.animating || dt <= 0 || !dt.isFinite) {
      return _state;
    }
    _elapsed = math.min(_duration, _elapsed + dt);
    if (_elapsed >= _duration) {
      _state = _state.copyWith(
          progress: _state.target, velocity: 0, phase: TurnPhase.idle);
      return _state;
    }
    final z = dampingRatio * _omega;
    final w = _omega * math.sqrt(1 - dampingRatio * dampingRatio);
    final x0 = _startProgress - _state.target;
    final b = (_startVelocity + z * x0) / w;
    final t = _elapsed, decay = math.exp(-z * t);
    final c = math.cos(w * t), sn = math.sin(w * t);
    final displacement = x0 * c + b * sn;
    final velocity = decay * (-z * displacement - x0 * w * sn + b * w * c);
    final progress = (_state.target + decay * displacement).clamp(0.0, 1.0);
    _state = _state.copyWith(
        progress: progress, velocity: velocity.clamp(-maxSpeed, maxSpeed));
    return _state;
  }

  void _beginAnimation({
    required double target,
    required double initialVelocity,
    required int direction,
  }) {
    // 夹住初速：过高的初速会让弹簧在远短于 minDuration 的时间内落定，
    // 破坏「时长 250–600ms」的约束；夹住后时长才真正由速度决定。
    final v =
        initialVelocity.clamp(-maxReleaseSpeed, maxReleaseSpeed).toDouble();
    final f = (v.abs() / maxReleaseSpeed).clamp(0.0, 1.0);
    final duration = maxDuration - (maxDuration - minDuration) * f;
    // 由期望时长反推角频率：欠阻尼弹簧包络 e^(-ζωt)，
    // 衰减到 settleError 所需时间 t = ln(1/settleError) / (ζω) = duration
    _omega = math.log(1 / settleError) / (dampingRatio * duration);
    _duration = duration;
    _elapsed = 0;
    _startProgress = _state.progress;
    _startVelocity = v;
    _state = TurnState(
      progress: _state.progress,
      velocity: v,
      phase: TurnPhase.animating,
      direction: direction,
      target: target,
    );
  }
}
