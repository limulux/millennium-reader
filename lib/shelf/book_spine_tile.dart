part of 'bookshelf.dart';

/// 单本书：书脊 ↔ 封面，带可打断的抽出动画。
///
/// 动画组成（对应需求「CurvedAnimation + 物理弹簧」）：
///   - 抽出位移/上抬/缩放：由 SpringSimulation 驱动（可过冲、可打断）
///   - 绕 Y 轴旋转 90°：由 CurvedAnimation 在弹簧进度 0.35–1.0 区间映射
/// 打断：再次点击时从当前 value 与 velocity 反向起跳，无残留状态。
class BookSpineTile extends StatefulWidget {
  const BookSpineTile({
    super.key,
    required this.book,
    required this.onOpen,
    this.onOpenFromShelf,
    this.onGrab,
    this.onPutBack,
    this.shelfTheme = ShelfTheme.standard,
    this.coverBuilder,
  });

  final BookData book;
  final void Function(BookData book) onOpen;
  final void Function(BookData book, Rect coverRect)? onOpenFromShelf;
  final VoidCallback? onGrab;

  /// 抽出的书还没打开就被再点一下推回书架时回调（放归架音效）。
  final VoidCallback? onPutBack;
  final ShelfTheme shelfTheme;
  final Widget Function(BookData book, double width, double height)?
      coverBuilder;

  @override
  State<BookSpineTile> createState() => BookSpineTileState();
}

class BookSpineTileState extends State<BookSpineTile>
    with TickerProviderStateMixin {
  /// 无界控制器：弹簧允许过冲（真实感来自「不完美」）。
  late final AnimationController _pull =
      AnimationController.unbounded(vsync: this);

  /// 旋转只取弹簧进度的后 65%，并用非线性曲线映射。
  ///
  /// 注意：不能直接把无界控制器交给 [CurvedAnimation] ——
  /// 弹簧过冲时 value 会 > 1，CurvedAnimation 内部断言 `t ∈ [0, 1]`，
  /// debug 模式下会直接抛断言。所以先夹一层 [_ClampedAnimation]。
  late final Animation<double> _rotate = CurvedAnimation(
    parent: _ClampedAnimation(_pull),
    curve: const Interval(0.32, 1.0, curve: Curves.easeOutCubic),
  );

  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    // 比原来略慢、略柔：抽出像把书从柜里「请」出来，而不是弹出去。
    stiffness: 170.0,
    damping: 16.0,
  );

  bool _extracted = false;
  bool _openNotified = false;
  bool _inTransit = false;

  /// 把抽出的那本书画在 Overlay 里（所有书之上、且不被 ListView 裁剪）。
  ///
  /// 之前直接画在 ListView 的 item 里，有两个无法在 item 内解决的问题：
  ///   1) ListView 会裁剪视口外的部分 → 封面比书脊宽，转到一半就被切掉；
  ///   2) item 按列表顺序绘制 → 右边的书盖住抽出的封面（z-order 错）。
  /// 用 [OverlayPortal] + [CompositedTransformFollower] 把同一套姿态
  /// 跟随到 Overlay 顶层绘制，原位置只留一个同尺寸的占位（同时作为 link 的 target）。
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final GlobalKey _coverKey = GlobalKey();

  /// 抽出完成后让「封面正对读者」停留一瞬，再把书交给开书动画。
  ///
  /// 交接之后槽位一直保持空白，直到阅读页完全关闭、由书架调用
  /// [settleBack] 把书放回并播放落位回弹 —— 不再用定时器「猜」读者什么时候
  /// 看完书。之前的定时器方案里，快速关书会撞上定时器，书脊槽位已经/尚未
  /// 复位，导致下一次点书没有开书动画，甚至书抽走后卡在书架里。
  Timer? _holdTimer;

  /// 闭书返回后的「落位」动画：书脊从微微浮起、侧倾的状态落进卡槽，
  /// 以 easeOutBack 收尾（有一点点过冲，像真的把书按回书架）。
  late final AnimationController _landing = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 460),
      value: 1);

  /// 书回到书架时调用：播放落位回弹。
  void landBack() => settleBack();

  /// 阅读器已经占住这本书：书架槽位进入「暂离」状态（空白），
  /// 直到 [settleBack]。用于从续读卡开书等不经过抽书动画的入口。
  void holdForOpen() {
    if (!mounted) return;
    _holdTimer?.cancel();
    _landing.stop();
    _landing.value = 1;
    _pull.stop();
    _pull.value = 0;
    if (_portal.isShowing) _portal.hide();
    setState(() {
      _extracted = false;
      _openNotified = true;
      _inTransit = true;
    });
  }

  /// 阅读页完全关闭：书回到槽位，并播放一次落位回弹。
  ///
  /// 由书架在路由关闭动画结束后调用，必须同步复位所有状态，
  /// 这样返回后的第一次点击就能完整地重新抽出书来。
  void settleBack({bool animate = true}) {
    if (!mounted) return;
    _holdTimer?.cancel();
    _pull.stop();
    _pull.value = 0;
    if (_portal.isShowing) _portal.hide();
    setState(() {
      _extracted = false;
      _openNotified = false;
      _inTransit = false;
    });
    if (animate) {
      _landing.forward(from: 0);
    } else {
      _landing.stop();
      _landing.value = 1;
    }
  }

  @override
  void initState() {
    super.initState();
    _pull.addListener(_syncPortal);
  }

  /// 合并两个动画的监听器只创建一次（原来在 build 里每次
  /// `Listenable.merge([...])` 都会新建一个合并对象，AnimatedBuilder 每次
  /// 重建都要重新摘挂监听）。
  late final Listenable _motion = Listenable.merge(<Listenable>[_pull, _landing]);

  void _syncPortal() {
    final show = _pull.value > 0.001;
    if (show == _portal.isShowing) return;
    if (show) {
      _portal.show();
    } else {
      _portal.hide();
    }
  }

  @override
  void dispose() {
    _holdTimer?.cancel();
    _pull.removeListener(_syncPortal);
    _pull.dispose();
    _landing.dispose();
    super.dispose();
  }

  void _onTap() {
    if (_openNotified || _inTransit) return;
    // 落位回弹还没结束就被点中：立刻收住回弹，从当前姿态起抽。
    if (_landing.value < 1) {
      _landing.stop();
      _landing.value = 1;
    }
    if (!_extracted) widget.onGrab?.call();
    setState(() => _extracted = !_extracted);
    if (!_extracted) {
      _openNotified = false;
      widget.onPutBack?.call();
    }
    // 从当前值与当前速度起跳 → 天然可打断
    _pull
        .animateWith(SpringSimulation(
          _spring,
          _pull.value,
          _extracted ? 1.0 : 0.0,
          _pull.velocity,
        ))
        .whenCompleteOrCancel(_onAnimationSettled);
  }

  /// 弹簧落定后的兜底触发。
  ///
  /// build 里的 `pull > 0.96` 判断依赖动画最后一次 rebuild 恰好越过阈值；
  /// 万一落定时停在阈值下方，就永远进不了阅读器（书抽出去了却卡在书架）。
  /// 动画被再次点击打断时这个回调同样会走，所以要再核对一次状态。
  void _onAnimationSettled() {
    if (!mounted || !_extracted || _openNotified) return;
    _scheduleOpen();
  }

  /// 把封面位置交给开书动画。书架槽位保持空白，直到阅读页关闭后
  /// 由书架调用 [settleBack] 放回；没有交接回调（独立使用）时立即归位。
  void _scheduleOpen() {
    if (_openNotified || _inTransit) return;
    _openNotified = true;
    _holdTimer?.cancel();
    _holdTimer = Timer(const Duration(milliseconds: 120), () {
      if (!mounted) return;
      final box = _coverKey.currentContext?.findRenderObject();
      Rect? source;
      if (box is RenderBox && box.hasSize) {
        final rect = MatrixUtils.transformRect(
            box.getTransformTo(null), Offset.zero & box.size);
        if (rect.isFinite && !rect.isEmpty) source = rect;
      }
      if (source != null && widget.onOpenFromShelf != null) {
        setState(() => _inTransit = true);
        _pull.stop();
        if (_portal.isShowing) _portal.hide();
        widget.onOpenFromShelf!(widget.book, source);
      } else {
        // 独立使用时没人负责还书：打开后把书脊放回原位。
        if (_portal.isShowing) _portal.hide();
        _pull.stop();
        _pull.value = 0;
        setState(() {
          _extracted = false;
          _openNotified = false;
          _inTransit = false;
        });
        widget.onOpen(widget.book);
      }
    });
  }

  /// 书的完整姿态（书脊 + 封面 + 投影 + 全部变换）。
  ///
  /// 列表内与 Overlay 里各画一份，保证像素级一致。
  Widget _buildBody({
    required double pull,
    required double rot,
    required double tilt,
    required double width,
    required double height,
    required double coverWidth,
    required BookTheme theme,
  }) {
    final scale = 1 + 0.10 * pull;
    final lift = height * 0.09 * pull;
    final forward = width * 0.16 * pull;
    // 整本书（投影 + 书脊）绕书脊中轴旋转 / 上抬 / 放大。
    final bookMatrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0012) // 透视
      ..multiply(Matrix4.translationValues(forward, -lift, 0))
      ..multiply(Matrix4.diagonal3Values(scale, scale, 1))
      ..multiply(Matrix4.rotationY(math.pi / 2 * rot));

    // 封面：把「绕铰链预旋转 -90°」与「整本书的旋转」合成**一个**矩阵。
    //
    // 不能拆成两层 Transform（外层转 rot*90°，内层预转 -90°）：
    // 内层矩阵单独是奇异的（cos(-90°) = 0），CanvasKit 遇到奇异矩阵会把
    // 整个子树连同子节点一起裁掉 —— 浏览器里封面完全不画（flutter test 的
    // CPU Skia 不会，所以测试看不出来）。合成后只有 rot = 0 那一瞬是奇异的，
    // 而那一刻封面正好侧对读者，本来就不可见。
    //
    // 铰链在书脊中轴（stack 中心）：封面左边缘贴住转轴，转到一半时封面从
    // 书脊背后翻出来、以书脊为左边；若绕封面自身中心转，封面会从书脊两侧
    // 同时伸出，像书从中间翻开。
    final coverMatrix = Matrix4.identity()
      ..setEntry(3, 2, 0.0012)
      ..multiply(Matrix4.translationValues(forward, -lift, 0))
      ..multiply(Matrix4.diagonal3Values(scale, scale, 1))
      ..multiply(Matrix4.rotationY(math.pi / 2 * rot))
      ..multiply(Matrix4.rotationY(-math.pi / 2))
      ..multiply(Matrix4.translationValues(width / 2, height / 2, 0))
      ..multiply(Matrix4.translationValues(0, -height / 2, 0));

    return SizedBox(
      width: width,
      height: height,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.center,
        children: <Widget>[
          Transform(
            transform: bookMatrix,
            alignment: Alignment.center,
            child: SizedBox(
              width: width,
              height: height,
              child: Stack(
                clipBehavior: Clip.none,
                alignment: Alignment.center,
                children: <Widget>[
                  // 投影：分层渐变，不用模糊
                  Positioned(
                    left: 2,
                    right: -3,
                    top: 6,
                    bottom: -4,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: <Color>[
                            theme.shadowTint.withValues(
                              alpha: widget.shelfTheme.dropShadow *
                                  (0.4 + 0.6 * pull),
                            ),
                            theme.shadowTint.withValues(alpha: 0),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // 书脊面：朝向读者。转过 90° 后自然收窄成一条线。
                  // 已经烘焙成贴图的直接贴图（透视旋转时只需贴图程序），
                  // 尚未烘焙好的退回现场绘制。
                  Transform.rotate(
                    angle: tilt * (1 - pull),
                    child: _BakedSpine(
                      book: widget.book,
                      theme: theme,
                      shelfTheme: widget.shelfTheme,
                      width: width,
                      height: height,
                      seed: staticSeed(widget.book.id, 0),
                    ),
                  ),
                ],
              ),
            ),
          ),

          // 封面面：必须用 Positioned —— Stack 给非定位子元素的是 loose 约束
          // （最大宽度 = 书脊宽度），封面会被夹到书脊宽 → 文字逐字换行。
          Positioned(
            left: width / 2,
            top: 0,
            width: coverWidth,
            height: height,
            child: Transform(
              transform: coverMatrix,
              alignment: Alignment.topLeft,
              child: BookCoverView(
                key: _coverKey,
                book: widget.book,
                width: coverWidth,
                height: height,
                rotation: rot,
                coverBuilder: widget.coverBuilder,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;
    final width = shelfSpineWidth(widget.shelfTheme, widget.book);
    final height = widget.shelfTheme.bookHeight;
    final coverWidth = height * widget.shelfTheme.coverAspect;
    // 倾斜角：绕 0 对称抖动（注意不能用 jitter(0, ...)，基数为 0 时恒得 0）
    final tilt = SeededRng(widget.book.id).signed(7) *
        widget.shelfTheme.tiltDegrees *
        math.pi /
        180.0;

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _onTap,
      child: AnimatedBuilder(
        animation: _motion,
        builder: (context, _) {
          final hidden = _inTransit;
          final pull = hidden ? 0.0 : _pull.value.clamp(0.0, 1.25);
          final rot = hidden ? 0.0 : _rotate.value.clamp(0.0, 1.0);

          // 抽出完成 → 通知打开阅读器（只触发一次）
          if (!hidden && _extracted && pull > 0.96 && !_openNotified) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _scheduleOpen();
            });
          }

          final Widget body = hidden
              ? const SizedBox.shrink()
              : _buildBody(
                  pull: pull,
                  rot: rot,
                  tilt: tilt,
                  width: width,
                  height: height,
                  coverWidth: coverWidth,
                  theme: theme,
                );
          final showing = _portal.isShowing;

          // OverlayPortal 必须始终留在树上（暂离时只把内容变空）：
          // 如果暂离时把它整个摘掉，下一次抽书的 controller.show() 会在
          // 它重新挂载之前被调用，浮层弹不出来 —— 书被抽走却看不见，
          // 最后退化成没有动画的普通页面跳转。
          final tile = OverlayPortal(
            controller: _portal,
            overlayChildBuilder: (context) => Positioned(
              left: 0,
              top: 0,
              child: hidden
                  ? const SizedBox.shrink()
                  : IgnorePointer(
                      child: CompositedTransformFollower(
                        link: _link,
                        showWhenUnlinked: false,
                        child: body,
                      ),
                    ),
            ),
            child: CompositedTransformTarget(
              link: _link,
              // 浮起时原位置只留同尺寸占位（仍作为 link 的 target）。
              // 不能用 Opacity(0) 隐藏：那样 LeaderLayer 不绘制，follower 会脱链。
              child: (hidden || showing)
                  ? SizedBox(width: width, height: height)
                  : body,
            ),
          );
          // 落位回弹：书从微微浮起、侧倾的状态按进卡槽。
          //
          // 这里始终保留同一个 Transform 包裹层（静止时为单位矩阵），
          // 不在动画开始/结束时增删外层组件 —— 那会让 OverlayPortal
          // 被销毁重建，controller 与浮层短暂脱钩，紧接着的抽书就会
          // 「书抽走了但封面浮层弹不出来」。
          final Matrix4 m;
          if (hidden || _landing.value >= 1) {
            m = Matrix4.identity();
          } else {
            final t = Curves.easeOutBack.transform(_landing.value);
            // 只用 2D 位移 + 轻微缩放做落位回弹：带透视的三维变换会让
            // 整个书脊首次进入离屏 3D 变换管线（浏览器当场编译着色器，
            // 表现为关书后卡一下）；2D 变换没有这笔一次性开销。
            m = Matrix4.identity()
              ..multiply(Matrix4.translationValues(0, -14 * (1 - t), 0))
              ..multiply(Matrix4.diagonal3Values(
                  1 + .04 * (1 - t), 1 + .025 * (1 - t), 1));
          }
          return Transform(
            transform: m,
            alignment: Alignment.bottomCenter,
            child: tile,
          );
        },
      ),
    );
  }
}
