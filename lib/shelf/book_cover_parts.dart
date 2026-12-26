part of 'bookshelf.dart';

/// 书脊绘制：优先用离线烘焙的贴图，没有时现场画。
class _BakedSpine extends StatelessWidget {
  const _BakedSpine({
    required this.book,
    required this.theme,
    required this.shelfTheme,
    required this.width,
    required this.height,
    required this.seed,
  });

  final BookData book;
  final BookTheme theme;
  final ShelfTheme shelfTheme;
  final double width;
  final double height;
  final int seed;

  @override
  Widget build(BuildContext context) {
    // 0.2.6：静态书架一律现场画 SpinePainter，不再用离线烘焙贴图替换。
    // 真机（Android）上烘焙贴图在约 1 秒后替换掉首帧的现场绘制，
    // 会把「第X部」/卷号/丝带书签全部丢掉（Web 正常、Android 复现）；
    // 用户明确喜欢首帧现场画的样子。滚动/抽出旋转时现画稍重，但内容永远一致。
    return CustomPaint(
      painter: SpinePainter(
        book: book,
        theme: theme,
        shelfTheme: shelfTheme,
        seed: seed,
      ),
      size: Size(width, height),
    );
  }
}

class BookCoverView extends StatelessWidget {
  const BookCoverView({
    super.key,
    required this.book,
    required this.width,
    required this.height,
    required this.rotation,
    this.coverBuilder,
  });

  final BookData book;
  final double width;
  final double height;
  final double rotation;
  final Widget Function(BookData book, double width, double height)?
      coverBuilder;

  @override
  Widget build(BuildContext context) {
    final theme =
        Theme.of(context).extension<BookTheme>() ?? BookTheme.standard;
    final dpr =
        (MediaQuery.maybeDevicePixelRatioOf(context) ?? 2.0).clamp(1.5, 2.5);

    // 排队烘焙一张贴图（幂等）；已烘焙好就直接贴图，不再画封面子树。
    CoverBakeCache.ensure(
      book: book,
      width: width,
      height: height,
      theme: theme,
      pixelRatio: dpr,
    );

    // 不再用 ValueListenableBuilder 全局监听 CoverBakeCache.revision：
    // 每烘焙好一张封面 revision 都会 +1，所有在树上的封面控件（含大量
    // 静止、根本看不见封面的书脊）都会被重建一次。
    // 抽书时 BookSpineTile 每帧都在重建，这里每次 build 查一次 peek 即可
    // 在烘焙完成后无缝切到贴图；静止时封面侧对读者不可见，无需通知。
    final baked = CoverBakeCache.peek(
      book: book,
      width: width,
      height: height,
      theme: theme,
      pixelRatio: dpr,
    );
    if (baked != null) {
      return SizedBox(
        width: width,
        height: height,
        child: RawImage(
          image: baked,
          width: width,
          height: height,
          fit: BoxFit.fill,
          filterQuality: FilterQuality.medium,
        ),
      );
    }
    // 书脊静止时封面正好侧对读者（rot=0），整棵封面子树不可见：
    // 没烘焙好之前不必把它建出来，省掉每本书的字形排版与子树构建。
    if (rotation <= 0.001) {
      return SizedBox(width: width, height: height);
    }
    return _buildLive(theme);
  }

  Widget _buildLive(BookTheme theme) {
    final face = coverBuilder?.call(book, width, height) ??
        buildCoverImage(
          path: book.coverPath,
          width: width,
          height: height,
          fallbackColor: theme.inkFaint,
        );
    return CustomPaint(
      foregroundPainter: CoverFinishPainter(rotation: rotation, theme: theme),
      child: Padding(
        padding: const EdgeInsets.only(right: 4, bottom: 4),
        child: ClipRRect(
          borderRadius: const BorderRadius.all(Radius.circular(2)),
          child: FittedBox(
              fit: BoxFit.fill,
              child: SizedBox(
                width: width,
                height: height,
                child: face,
              )),
        ),
      ),
    );
  }
}

/// 预热用：把抽出的封面装饰层（压边、书口、渐变高光、圆角抗锯齿）
/// 画进 1 个像素，让浏览器提前编译对应的绘制程序。绘制逻辑与
/// [CoverFinishPainter] 完全一致，只是整体缩到 1px。
class CoverFinishWarmupPainter extends CustomPainter {
  const CoverFinishWarmupPainter({required this.theme});
  final BookTheme theme;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(size.width / 60);
    CoverFinishPainter(rotation: .55, theme: theme)
        .paint(canvas, const Size(60, 84));
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant CoverFinishWarmupPainter old) =>
      old.theme != theme;
}

/// 黄铜书挡：竖板顶住最后一本书，底座压在层板上，向右投一道影。
class _Bookend extends StatelessWidget {
  const _Bookend({required this.k, required this.shelfTheme, required this.height});

  final double k;
  final ShelfTheme shelfTheme;
  final double height;

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: SizedBox(
          width: 10 * k,
          height: height,
          child: CustomPaint(
              painter: _BookendPainter(shelfTheme: shelfTheme, k: k)),
        ),
      );
}

class _BookendPainter extends CustomPainter {
  const _BookendPainter({required this.shelfTheme, required this.k});

  final ShelfTheme shelfTheme;
  final double k;

  @override
  void paint(Canvas canvas, Size size) {
    final plateW = 4.2 * k;
    final brass = shelfTheme.brass;
    final warm = Color.lerp(brass, shelfTheme.lamp, .35)!;
    final dark = Color.lerp(brass, const Color(0xFF120B06), .62)!;

    // 竖板投在背板上的影
    canvas.drawRect(
      Rect.fromLTWH(plateW, 6 * k, size.width - plateW, size.height - 9 * k),
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0x550B0604), Color(0x000B0604)],
        ).createShader(
            Rect.fromLTWH(plateW, 6 * k, size.width - plateW, size.height)),
    );
    // 竖板：圆头 + 金属渐变
    final plate = RRect.fromRectAndCorners(
      Rect.fromLTWH(0, 0, plateW, size.height - 3.2 * k),
      topLeft: Radius.circular(plateW * .5),
      topRight: Radius.circular(plateW * .5),
    );
    canvas.drawRRect(
      plate,
      Paint()
        ..shader = LinearGradient(
          colors: [dark, brass, warm, brass, dark],
          stops: const [0, .28, .52, .74, 1],
        ).createShader(plate.outerRect),
    );
    // 圆头高光
    canvas.drawLine(
      Offset(plateW * .28, 1.4 * k),
      Offset(plateW * .72, 1.4 * k),
      Paint()
        ..color = Colors.white.withValues(alpha: .5)
        ..strokeWidth = 1,
    );
    // 底座：向右延伸压在层板上
    final foot = RRect.fromRectAndRadius(
      Rect.fromLTWH(0, size.height - 3.2 * k, size.width, 3.2 * k),
      Radius.circular(1.2 * k),
    );
    canvas.drawRRect(
      foot,
      Paint()
        ..shader = LinearGradient(
          colors: [brass, dark],
        ).createShader(Rect.fromLTWH(0, size.height - 3.2 * k, size.width, 3.2 * k)),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, size.height - 3.2 * k, size.width, .8 * k),
      Paint()..color = warm.withValues(alpha: .6),
    );
  }

  @override
  bool shouldRepaint(covariant _BookendPainter old) =>
      old.shelfTheme != shelfTheme || old.k != k;
}

/// 把无界动画的值夹到 [0, 1]，供 [CurvedAnimation] 安全使用。
///
/// 弹簧允许过冲（value > 1），而曲线要求参数落在 [0, 1] 内。
/// 监听器与状态原样转发，语义与被包装的动画一致。
class _ClampedAnimation extends Animation<double> {
  _ClampedAnimation(this._parent);

  final Animation<double> _parent;

  @override
  double get value => _parent.value.clamp(0.0, 1.0);

  @override
  AnimationStatus get status => _parent.status;

  @override
  void addListener(VoidCallback listener) => _parent.addListener(listener);

  @override
  void removeListener(VoidCallback listener) =>
      _parent.removeListener(listener);

  @override
  void addStatusListener(AnimationStatusListener listener) =>
      _parent.addStatusListener(listener);

  @override
  void removeStatusListener(AnimationStatusListener listener) =>
      _parent.removeStatusListener(listener);
}
