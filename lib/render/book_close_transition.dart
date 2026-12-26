import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/physics.dart';

/// 合书动画：退出阅读器时书页合拢、书脊回正，带轻微回弹。
///
/// 物理弹簧驱动（不是线性缓动）：damping 偏小 → 落定时有一次轻微过冲，
/// 正好对应「书页合上后轻微弹回」的真实感。
class BookCloseTransition extends StatefulWidget {
  const BookCloseTransition({
    super.key,
    required this.child,
    required this.onClosed,
    this.enabled = true,
  });

  final Widget child;

  /// 合拢完成回调（此时才真正 pop 路由）。
  final VoidCallback onClosed;

  /// 对应 debug flag「合书动画」；关闭时直接回调，不做动画。
  final bool enabled;

  @override
  State<BookCloseTransition> createState() => BookCloseTransitionState();
}

class BookCloseTransitionState extends State<BookCloseTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c =
      AnimationController.unbounded(vsync: this);

  static const SpringDescription _spring = SpringDescription(
    mass: 1.0,
    stiffness: 120.0,
    damping: 14.0, // 欠阻尼 → 轻微回弹
  );

  bool _notified = false;

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// 触发合书。
  void close() {
    if (!widget.enabled) {
      widget.onClosed();
      return;
    }
    _c.animateWith(SpringSimulation(_spring, _c.value, 1.0, 0));
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final t = _c.value.clamp(0.0, 1.15);

        if (t > 0.97 && !_notified) {
          _notified = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onClosed();
          });
        }

        // 书页向书脊合拢：绕左侧（书脊）转 + 宽度收窄
        final progress = t.clamp(0.0, 1.0);
        final fade = ((progress - .65) / .35).clamp(0.0, 1.0);
        final matrix = Matrix4.identity()
          ..setEntry(3, 2, 0.0012)
          ..multiply(Matrix4.translationValues(0, 6 * progress, 0))
          ..multiply(Matrix4.rotationY(-math.pi / 2 * 0.88 * progress))
          ..multiply(Matrix4.diagonal3Values(
              1 - 0.06 * progress, 1 - .025 * progress, 1));

        return Opacity(
          opacity: 1 - Curves.easeIn.transform(fade),
          child: Transform(
            transform: matrix,
            alignment: Alignment.centerLeft,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(5 * progress),
              child: child,
            ),
          ),
        );
      },
      child: widget.child,
    );
  }
}
