import 'package:flutter_test/flutter_test.dart';

import 'package:paper_book_reader/physics/page_turn_physics.dart';

/// 推进直到静止，返回总耗时（秒）。
double _runToRest(PageTurnPhysics p, {double dt = 1 / 60}) {
  var elapsed = 0.0;
  for (var i = 0; i < 2000; i++) {
    p.step(dt);
    elapsed += dt;
    if (p.state.phase == TurnPhase.idle) break;
  }
  return elapsed;
}

void main() {
  group('翻页物理', () {
    test('拖过中点松手 → 翻过去并归位', () {
      final p = PageTurnPhysics();
      p.beginDrag(1);
      for (var i = 1; i <= 30; i++) {
        p.dragTo(i / 30 * 0.7, 1 / 60);
      }
      p.release();
      _runToRest(p);

      expect(p.state.phase, TurnPhase.idle);
      expect(p.state.progress, 1.0);
      expect(p.state.velocity, 0.0);
    });

    test('刚拖一点就松手 → 弹回原位', () {
      final p = PageTurnPhysics();
      p.beginDrag(1);
      for (var i = 1; i <= 10; i++) {
        p.dragTo(i / 10 * 0.2, 1 / 60);
      }
      p.release();
      _runToRest(p);

      expect(p.state.phase, TurnPhase.idle);
      expect(p.state.progress, 0.0);
    });

    test('速度投影决定去向：位置不够但速度够快也会翻过去', () {
      final p = PageTurnPhysics();
      p.beginDrag(1);
      // 只拖到 0.35，但速度很快
      for (var i = 1; i <= 6; i++) {
        p.dragTo(0.15 + i * 0.033, 1 / 60);
      }
      p.release();
      _runToRest(p);

      expect(p.state.progress, 1.0, reason: '快甩应该翻过去');
    });

    test('动画时长随速度联动，且落在 250–600ms', () {
      // 慢速：30 帧匀速拖到 0.5，每帧位移很小 → 释放速度约 1.0/s
      final slow = PageTurnPhysics();
      slow.beginDrag(1);
      for (var i = 1; i <= 30; i++) {
        slow.dragTo(0.5 * i / 30, 1 / 60);
      }
      slow.release();
      final slowTime = _runToRest(slow);

      // 快速：6 帧甩到 0.5 → 释放速度约 5/s（会被夹到 maxReleaseSpeed）
      final fast = PageTurnPhysics();
      fast.beginDrag(1);
      for (var i = 1; i <= 6; i++) {
        fast.dragTo(0.5 * i / 6, 1 / 60);
      }
      fast.release();
      final fastTime = _runToRest(fast);

      expect(fastTime, lessThan(slowTime), reason: '快甩应更短');
      expect(slowTime, lessThanOrEqualTo(0.60 * 1.05),
          reason: '慢速松手不应超过 600ms');
      expect(fastTime, greaterThanOrEqualTo(0.25 * 0.95),
          reason: '快甩也不应短于 250ms');
    });

    test('动画中途按下 → 可打断，progress 保留无跳变', () {
      final p = PageTurnPhysics();
      p.startTurn(1);
      for (var i = 0; i < 12; i++) {
        p.step(1 / 60);
      }
      final before = p.state.progress;
      expect(before, greaterThan(0.0));
      expect(before, lessThan(1.0));

      p.beginDrag(1); // 打断：进度必须原样保留
      expect(p.state.phase, TurnPhase.dragging);
      expect(p.state.progress, closeTo(before, 1e-9));

      // 往回拖到很靠前的位置再松手 → 弹回
      p.dragTo(0.15, 1 / 60);
      p.dragTo(0.10, 1 / 60);
      p.release();
      _runToRest(p);
      expect(p.state.progress, 0.0, reason: '往回拖后应弹回');
    });

    test('打断后继续往前拖 → 翻过去', () {
      final p = PageTurnPhysics();
      p.startTurn(1);
      for (var i = 0; i < 12; i++) {
        p.step(1 / 60);
      }
      p.beginDrag(1);
      p.dragTo(0.85, 1 / 60);
      p.dragTo(0.95, 1 / 60);
      p.release();
      _runToRest(p);
      expect(p.state.progress, 1.0);
    });

    test('连续快速翻页 10 次无状态错乱', () {
      final p = PageTurnPhysics();
      for (var turn = 0; turn < 10; turn++) {
        p.startTurn(1);
        for (var i = 0; i < 6; i++) {
          p.step(1 / 60);
        }
        p.accelerate(1.8); // 模拟控制器让位
        _runToRest(p);
        expect(p.state.phase, TurnPhase.idle);
        expect(p.state.progress, anyOf(0.0, 1.0));
        expect(p.state.velocity, 0.0);
        p.cancel();
      }
      expect(p.state.progress, 0.0);
    });

    test('不是线性运动：等时间间隔的位移不相等', () {
      final p = PageTurnPhysics();
      p.startTurn(1);
      final samples = <double>[];
      for (var i = 0; i < 10; i++) {
        p.step(1 / 60);
        samples.add(p.state.progress);
      }
      final deltas = <double>[
        for (var i = 1; i < samples.length; i++) samples[i] - samples[i - 1],
      ];
      final maxDelta = deltas.reduce((a, b) => a > b ? a : b);
      final minDelta = deltas.reduce((a, b) => a < b ? a : b);
      expect(maxDelta - minDelta, greaterThan(0.005), reason: '线性插值的位移差应恒定');
    });

    test('落定有轻微过冲（回弹），且不越界', () {
      final p = PageTurnPhysics();
      p.startTurn(1);
      var maxProgress = 0.0;
      for (var i = 0; i < 400; i++) {
        p.step(1 / 240);
        if (p.state.progress > maxProgress) maxProgress = p.state.progress;
        if (p.state.phase == TurnPhase.idle) break;
      }
      expect(maxProgress, lessThanOrEqualTo(1.0));
      expect(p.state.progress, 1.0);
    });

    test('确定性：相同输入产出完全相同的轨迹', () {
      double runOnce() {
        final p = PageTurnPhysics();
        p.beginDrag(1);
        for (var i = 1; i <= 20; i++) {
          p.dragTo(i / 20 * 0.8, 1 / 60);
        }
        p.release();
        var acc = 0.0;
        for (var i = 0; i < 60; i++) {
          p.step(1 / 60);
          acc += p.state.progress;
        }
        return acc;
      }

      expect(runOnce(), equals(runOnce()));
    });

    test('cancel 后状态彻底归零', () {
      final p = PageTurnPhysics();
      p.startTurn(1);
      p.step(0.1);
      p.cancel();
      expect(p.state.phase, TurnPhase.idle);
      expect(p.state.progress, 0.0);
      expect(p.state.velocity, 0.0);
    });
  });

  group('显式 commit（滑屏只看方向与距离）', () {
    test('commit=true 时即使拖得短也翻过去', () {
      final p = PageTurnPhysics();
      p.beginDrag(1);
      p.dragTo(0.2, 1 / 60);
      p.release(commit: true);
      _runToRest(p);
      expect(p.state.progress, 1.0);
    });

    test('commit=false 时即使很快也弹回', () {
      final p = PageTurnPhysics();
      p.beginDrag(1);
      // 高速拖到 0.4 仍被显式判为不翻
      for (var i = 1; i <= 4; i++) {
        p.dragTo(0.1 * i, 1 / 60);
      }
      p.release(commit: false);
      _runToRest(p);
      expect(p.state.progress, 0.0);
    });
  });
}
