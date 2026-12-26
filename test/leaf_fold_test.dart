import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:paper_book_reader/render/leaf_fold.dart';
import 'package:paper_book_reader/physics/page_turn_physics.dart';

void main() {
  test('折线反射保持距离并将页角映射到触点', () {
    const leaf = Rect.fromLTRB(450, 0, 900, 600);
    final fold = LeafFold.calculate(leaf, const Offset(560, 510))!;
    expect((fold.reflect(leaf.bottomRight) - fold.finger).distance,
        lessThan(1e-8));
    expect(fold.signedDistance(fold.midpoint).abs(), lessThan(1e-8));
    for (final point in [...fold.flat, ...fold.folded]) {
      expect(
          (fold.reflect(fold.reflect(point)) - point).distance, lessThan(1e-8));
    }
    expect(fold.flat, isNotEmpty);
    expect(fold.folded, isNotEmpty);
  });

  test('弹簧轨迹与帧率无关，取消不会提交', () {
    final a = PageTurnPhysics()..startTurn(1);
    final b = PageTurnPhysics()..startTurn(1);
    a.step(0.12);
    for (var i = 0; i < 12; i++) {
      b.step(0.01);
    }
    expect(a.state.progress, closeTo(b.state.progress, 1e-9));
    expect(a.state.velocity, closeTo(b.state.velocity, 1e-9));
    final cancel = PageTurnPhysics()..beginDrag(1);
    cancel.dragTo(0.8, 0.1);
    cancel.release(cancel: true);
    cancel.step(1);
    expect(cancel.state.progress, 0);
  });

  test('跨书脊终点与目标页边缘对齐', () {
    final fold = LeafFold.calculate(
        const Rect.fromLTRB(450, 0, 900, 600), const Offset(0, 600))!;
    expect(fold.flat.every((p) => fold.signedDistance(p).abs() < 1e-8), isTrue);
    expect(
        (fold.reflect(const Offset(900, 600)) - const Offset(0, 600)).distance,
        lessThan(1e-8));
    expect((fold.reflect(const Offset(450, 0)) - const Offset(450, 0)).distance,
        lessThan(1e-8));
  });
}
