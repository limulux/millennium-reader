import 'dart:math' as math;
import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import '../physics/page_turn_physics.dart';
import '../randomness/seeded_rng.dart';
import 'page_turn_painter.dart';

/// 滑屏翻页的提交阈值：朝翻页方向拖过屏幕短边的 28%（≈ 1/4–1/3）就翻页。
/// 只看方向与距离，不再看甩动速度/速度投影，短距离慢拖也能翻页。
const double swipeCommitFraction = 0.28;

/// 翻页控制器：把「手势 → 物理 → 渲染状态」串起来。
///
/// 职责边界：
///   - 不做排版、不做绘制，只产出 [TurnViewState]
///   - 物理在 PageTurnPhysics（零 Flutter 依赖），这里只负责驱动与回调
///
/// 可打断：任何时刻按下手指都会进入 dragging，物理保留当前 progress 与速度；
/// 动画结束时必定 cancel() 归位，不存在半翻残留。
class PageTurnController {
  PageTurnController({
    required this._vsync,
    required this.onTurnStart,
    required this.onTurnProgress,
    required this.onTurnEnd,
    required this.onPageCommitted,
    this.bookId = 0,
  }) {
    _ticker = _vsync.createTicker(_onTick);
  }

  /// 翻页开始（用于触发翻页声 + 触觉反馈）。
  final void Function(int direction) onTurnStart;

  /// 拖动进度（用于音量渐入）。
  final void Function(double progress) onTurnProgress;

  /// 翻页结束。[committed] = true 表示翻过去了，false 表示弹回。
  final void Function(bool committed, int direction) onTurnEnd;

  /// 翻页成功，通知阅读器切换页内容。
  final void Function(int direction) onPageCommitted;

  final int bookId;

  final TickerProvider _vsync;
  late final Ticker _ticker;

  final PageTurnPhysics _physics = PageTurnPhysics();

  final ValueNotifier<TurnViewState> view =
      ValueNotifier<TurnViewState>(TurnViewState.idle);

  /// 翻页进行中（用于屏蔽其他 UI 的误触）。
  final ValueNotifier<bool> busy = ValueNotifier<bool>(false);

  Size _size = Size.zero;
  double _leafWidth = 0;
  int _pageIndex = 0;
  int _turnCount = 0;
  int? _pendingDirection;
  Duration _lastElapsed = Duration.zero;

  bool _verticalSwipe = false;
  double _dragTravel = 0;
  double _commitThreshold = 0;
  Offset? _finger;
  Offset? _releaseFinger;
  double _releaseProgress = 0;

  bool _disposed = false;

  TurnState get state => _physics.state;

  /// 由阅读器在翻页成功后更新，用于随机种子。
  set pageIndex(int value) => _pageIndex = value;

  // ———————————————————— 手势 ————————————————————

  Offset? _dragOrigin;
  Offset? _dragBaseFinger;
  double _dragBaseProgress = 0;

  void setViewport(Size size, {required bool spread}) {
    _size = size;
    _leafWidth = spread ? size.width / 2 : size.width;
  }

  void dragStart(Offset local, Size size,
      {required int direction, bool spread = false, bool vertical = false}) {
    final grabbing = _physics.state.phase == TurnPhase.animating;
    final old = _physics.state;
    final visibleFinger = grabbing
        ? (_animatedFinger(old) ??
            Offset(
                size.width -
                    old.progress * (spread ? size.width / 2 : size.width) * 2,
                size.height -
                    math.sin(math.pi * old.progress) * size.height * 0.12))
        : null;
    if (grabbing) {
      _ticker.stop();
      _lastElapsed = Duration.zero;
    }
    setViewport(size, spread: spread);
    _dragOrigin = local;
    // 垂直起手（上下角）只在全新拖动时生效；打断动画沿用水平拖动。
    _verticalSwipe = vertical && !grabbing;
    _dragBaseProgress = grabbing ? old.progress : 0;
    _dragTravel = grabbing ? _dragBaseProgress * _leafWidth * 1.4 : 0;
    _commitThreshold = size.shortestSide * swipeCommitFraction;
    _dragBaseFinger = visibleFinger ?? Offset(size.width, size.height);
    _finger = _dragBaseFinger;
    _releaseFinger = null;
    if (!grabbing) _turnCount++;
    _physics.beginDrag(grabbing ? old.direction : direction);
    busy.value = true;
    if (!grabbing) onTurnStart(direction);
    _emit();
  }

  void dragUpdate(Offset local, Size size, double dt) {
    final origin = _dragOrigin;
    if (origin == null || _physics.state.phase != TurnPhase.dragging) return;
    _size = size;
    final direction = _physics.state.direction;
    final dx = local.dx - origin.dx;
    final dy = local.dy - origin.dy;
    // 朝翻页方向的水平位移：下一页向左为正，上一页向右为正。
    final along = -dx * direction;
    // 从上下半区向纸内拉动的垂直位移：上半区向下、下半区向上为正。
    final inward = origin.dy >= size.height / 2 ? -dy : dy;
    final inwardRaw = inward.clamp(0.0, size.height);
    // 竖向从角起手直接按手指位移驱动折页（1:1）；水平拖动仍保留 0.45 的
    // 纵向分量折算，避免横向滑动时的轻微上下抖动把进度带快。
    // 竖向拖过提交阈值（28% 短边）时进度约 0.2，与水平滑一致，松手不再
    // 从「只抬一点」突然弹到整页翻过。
    final lift = inwardRaw * (_verticalSwipe ? 1.0 : 0.45);
    // 竖向起手只看向内位移（水平方向的抖动不参与，避免反向小位移把
    // 进度拉回）；水平起手才把纵向分量当辅助折叠量。
    final travel = _verticalSwipe
        ? lift
        : (along >= 0 ? math.max(along, lift) : along);
    final p =
        (_dragBaseProgress + travel / (_leafWidth * 1.4)).clamp(0.0, 0.999);
    final base = _dragBaseFinger ?? Offset(size.width, size.height);
    // 折角永远从纸面右下角（上一页镜像为左下角）掀起，不再把整页上下
    // 翻转成从顶边撕开的样子。
    _finger = Offset(base.dx - along,
        (base.dy - inward).clamp(size.height * 0.15, size.height));
    // 只按滑动的方向与距离判断是否翻页：水平拖 = 水平位移，垂直起手 = 垂直位移；
    // 打断动画时把已翻进度折算成等效位移，继续拖够/拖回都符合直觉。
    _dragTravel = _verticalSwipe
        ? inward
        : _dragBaseProgress * _leafWidth * 1.4 + along;
    _physics.dragTo(p, dt);
    onTurnProgress(p);
    _emit();
  }

  void dragEnd({double? velocityX, bool cancel = false}) {
    if (_physics.state.phase != TurnPhase.dragging) return;
    _releaseFinger = _finger;
    _releaseProgress = _physics.state.progress;
    _finger = null;
    _dragOrigin = null;
    _physics.release(
        velocity: velocityX == null
            ? null
            : -velocityX * _physics.state.direction / (_leafWidth * 1.4),
        cancel: cancel,
        commit: !cancel && _dragTravel >= _commitThreshold);
    _startTicker();
    _emit();
  }

  /// 点击左右 1/3 区域快速翻页。
  ///
  /// 动画进行中再次点击：排队一次，并把当前动画加速 1.8 倍让位，
  /// 保证「快速连续翻页 10 次」不丢状态、不叠动画。
  void tapTurn(int direction) {
    if (_physics.state.isBusy) {
      _pendingDirection = direction;
      _physics.accelerate(1.8);
      _startTicker();
      return;
    }
    _turnCount++;
    _verticalSwipe = false;
    _dragTravel = 0;
    _finger = null;
    _releaseFinger = null;
    _physics.startTurn(direction);
    onTurnStart(direction);
    _startTicker();
    _emit();
  }

  /// 立即归位（退出阅读器、切章节）。
  void reset() {
    _physics.cancel();
    _finger = null;
    _releaseFinger = null;
    _dragOrigin = null;
    _dragBaseFinger = null;
    _pendingDirection = null;
    _verticalSwipe = false;
    _dragTravel = 0;
    _commitThreshold = 0;
    _ticker.stop();
    _lastElapsed = Duration.zero;
    busy.value = false;
    _emit();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _ticker.dispose();
    view.dispose();
    busy.dispose();
  }

  // ———————————————————— 内部 ————————————————————

  Offset _endAnchor(double target) => target >= 0.5
      ? Offset(_size.width - (_leafWidth > 0 ? _leafWidth : _size.width) * 2,
          _size.height)
      : Offset(_size.width, _size.height);

  /// 动画期间的手指位置：从松手位置平滑过渡到终点锚点。
  ///
  /// 这里用的是几何插值（smoothstep），不是时间缓动——
  /// 时间完全由物理决定，这里只保证几何连续、不跳变。
  Offset? _animatedFinger(TurnState s) {
    final release = _releaseFinger;
    if (release == null) return null;
    final denom = s.target - _releaseProgress;
    final t = denom.abs() < 1e-6
        ? 1.0
        : ((s.progress - _releaseProgress) / denom).clamp(0.0, 1.0);
    return Offset.lerp(release, _endAnchor(s.target), t);
  }

  void _startTicker() {
    if (_disposed) return;
    busy.value = true;
    if (!_ticker.isActive) {
      _lastElapsed = Duration.zero;
      _ticker.start();
    }
  }

  void _onTick(Duration elapsed) {
    final dt = _lastElapsed == Duration.zero
        ? 0.0
        : (elapsed - _lastElapsed).inMicroseconds / 1e6;
    _lastElapsed = elapsed;

    final s = _physics.step(dt.clamp(0.0, 0.25));
    _emit();

    if (s.phase != TurnPhase.idle) return;

    _ticker.stop();
    _lastElapsed = Duration.zero;

    final committed = s.target >= 0.5;
    onTurnEnd(committed, s.direction);
    if (committed) onPageCommitted(s.direction);

    // 归位：确保下一帧一定是静止的整页
    _physics.cancel();
    _releaseFinger = null;
    _emit();

    final pending = _pendingDirection;
    _pendingDirection = null;
    if (pending != null) {
      tapTurn(pending);
    } else {
      busy.value = false;
    }
  }

  void _emit() {
    final s = _physics.state;
    Offset? finger;
    if (s.phase == TurnPhase.dragging) {
      finger = _finger;
    } else if (s.phase == TurnPhase.animating) {
      finger = _animatedFinger(s);
    }
    view.value = TurnViewState(
      turn: s,
      finger: finger,
      seed: turnSeed(
        bookId: bookId,
        pageIndex: _pageIndex,
        turnCount: _turnCount,
      ),
      turnCount: _turnCount,
    );
  }
}
