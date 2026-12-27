import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 老式木质收音机的配色（夜书房木色 + 黄铜 + 琥珀灯）。
class RadioPalette {
  static const Color room = Color(0xFF0C0806);
  static const Color wall = Color(0xFF120D09);
  static const Color woodOuter = Color(0xFF3A2113);
  static const Color woodBase = Color(0xFF5E3D27);
  static const Color woodLight = Color(0xFF8A5C39);
  static const Color woodDark = Color(0xFF2B1B11);
  static const Color woodDeep = Color(0xFF1C1009);
  static const Color lamp = Color(0xFFFFB45E);
  static const Color lampHot = Color(0xFFFFE1A8);
  static const Color brass = Color(0xFFD9B26A);
  static const Color brassDark = Color(0xFF8C6A34);
  static const Color ribbon = Color(0xFFB4462F);
  static const Color paper = Color(0xFFF4E9D2);
  static const Color paperDim = Color(0xFFCDBB9A);
  static const Color bakelite = Color(0xFF1A100B);
  static const Color glass = Color(0xFF17100A);
}

/// 房间背景：深木墙、桌面、头顶一盏暖灯的光池。静态，放 RepaintBoundary 里。
class RadioRoomPainter extends CustomPainter {
  const RadioRoomPainter({required this.lampOn});

  final bool lampOn;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF1B120C), RadioPalette.wall, Color(0xFF080504)],
          stops: [0, .45, 1],
        ).createShader(rect),
    );

    // 暖灯光池
    if (lampOn) {
      final center = Offset(w * .5, h * .12);
      final radius = math.max(w, h) * .72;
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            center: const Alignment(.0, -.78),
            radius: 1.0,
            colors: [
              RadioPalette.lamp.withValues(alpha: .28),
              RadioPalette.lamp.withValues(alpha: .10),
              Colors.transparent,
            ],
            stops: const [0, .34, 1],
          ).createShader(rect),
      );
      canvas.drawCircle(
        center,
        radius * .16,
        Paint()
          ..shader = RadialGradient(colors: [
            RadioPalette.lampHot.withValues(alpha: .22),
            Colors.transparent,
          ]).createShader(Rect.fromCircle(center: center, radius: radius * .16)),
      );
    }

    // 竖向木墙板
    final panel = Paint()
      ..color = Colors.black.withValues(alpha: .34)
      ..strokeWidth = 1.2;
    final step = math.max(46.0, w / 7);
    for (var x = -step * .3; x < w + step; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, h), panel);
      canvas.drawLine(Offset(x + 2, 0), Offset(x + 2, h),
          Paint()..color = RadioPalette.woodLight.withValues(alpha: .045));
    }
    // 细微木纹横向弧线
    final grain = Paint()
      ..color = RadioPalette.woodLight.withValues(alpha: .035)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    for (var i = 0; i < 16; i++) {
      final y = h * (i + .5) / 16;
      final p = Path()..moveTo(0, y);
      for (var x = 0.0; x < w; x += 26) {
        p.lineTo(x + 26, y + math.sin((x + i * 37) / 90) * 2.2);
      }
      canvas.drawPath(p, grain);
    }

    // 桌面
    final tableTop = h * .78;
    final table = Rect.fromLTRB(0, tableTop, w, h);
    canvas.drawRect(
      table,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            RadioPalette.woodDark.withValues(alpha: .92),
            const Color(0xFF120B07),
          ],
        ).createShader(table),
    );
    canvas.drawLine(
      Offset(0, tableTop),
      Offset(w, tableTop),
      Paint()
        ..color = RadioPalette.lamp.withValues(alpha: .12)
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant RadioRoomPainter old) => old.lampOn != lampOn;
}

/// 木壳：圆角厚木板 + 木纹 + 顶部高光 + 边角螺钉。
class WoodCabinetPainter extends CustomPainter {
  const WoodCabinetPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(26));

    // 木壳底部外侧的暗边厚度
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          rect.shift(const Offset(0, 5)), const Radius.circular(26)),
      Paint()..color = RadioPalette.woodDeep.withValues(alpha: .85),
    );

    canvas.save();
    canvas.clipRRect(rrect);
    // 主木色渐变：左上受光，右下压暗
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF7A5133),
            RadioPalette.woodBase,
            Color(0xFF3F2818),
            RadioPalette.woodDark,
          ],
          stops: [0, .32, .72, 1],
        ).createShader(rect),
    );
    // 中间受光带
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.15, -.55),
          radius: 1.15,
          colors: [
            RadioPalette.lamp.withValues(alpha: .16),
            Colors.transparent,
          ],
        ).createShader(rect),
    );

    // 木纹：一组缓慢起伏的流线
    for (var i = 0; i < 26; i++) {
      final y = size.height * (i + .5) / 26;
      final path = Path()..moveTo(-8, y);
      for (var x = 0.0; x <= size.width + 24; x += 24) {
        final wave = math.sin((x + i * 31) / 88) * 2.6 +
            math.sin((x - i * 17) / 41) * 1.1;
        path.lineTo(x, y + wave + (i % 4 == 0 ? 5 : 0));
      }
      final dark = i.isEven;
      canvas.drawPath(
        path,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = dark ? 1.1 : .8
          ..color = (dark
                  ? RadioPalette.woodDeep
                  : RadioPalette.woodLight)
              .withValues(alpha: dark ? .20 : .11),
      );
    }
    // 木节
    for (final c in [
      Offset(size.width * .83, size.height * .22),
      Offset(size.width * .14, size.height * .77),
      Offset(size.width * .70, size.height * .9),
    ]) {
      for (var r = 14.0; r > 2; r -= 3.2) {
        canvas.drawOval(
          Rect.fromCenter(center: c, width: r * 2.2, height: r * 1.15),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .8
            ..color = RadioPalette.woodDeep.withValues(alpha: .14),
        );
      }
    }

    // 顶部受光高光
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, 3),
      Paint()..color = RadioPalette.lampHot.withValues(alpha: .22),
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, 3, size.height),
      Paint()..color = RadioPalette.lampHot.withValues(alpha: .10),
    );
    // 内圈压边
    canvas.drawRRect(
      rrect.deflate(9),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = RadioPalette.woodDeep.withValues(alpha: .55),
    );
    canvas.drawRRect(
      rrect.deflate(10.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .8
        ..color = RadioPalette.lamp.withValues(alpha: .10),
    );
    canvas.restore();

    // 外沿细高光
    canvas.drawRRect(
      rrect.deflate(.8),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = RadioPalette.lamp.withValues(alpha: .18),
    );

    // 四角黄铜螺钉
    for (final p in [
      const Offset(20, 20),
      Offset(size.width - 20, 20),
      Offset(20, size.height - 20),
      Offset(size.width - 20, size.height - 20),
    ]) {
      canvas.drawCircle(
          p,
          5.2,
          Paint()
            ..shader = const RadialGradient(
              center: Alignment(-.4, -.4),
              colors: [RadioPalette.lampHot, RadioPalette.brass, RadioPalette.brassDark],
            ).createShader(Rect.fromCircle(center: p, radius: 5.2)));
      canvas.drawLine(
        p + const Offset(-2.6, -2.0),
        p + const Offset(2.6, 2.0),
        Paint()
          ..color = RadioPalette.woodDeep.withValues(alpha: .6)
          ..strokeWidth = 1,
      );
    }
  }

  @override
  bool shouldRepaint(covariant WoodCabinetPainter oldDelegate) => false;
}

/// 调频刻度盘：琥珀玻璃、刻度、数字、红色指针。
class RadioDialPainter extends CustomPainter {
  const RadioDialPainter({
    required this.progress,
    required this.playing,
  });

  final double progress;
  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(9));
    canvas.save();
    canvas.clipRRect(rr);

    // 玻璃底
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Color(0xFF2A1B0E),
            Color(0xFF3D2814),
            Color(0xFF23160B),
          ],
          stops: [0, .45, 1],
        ).createShader(rect),
    );
    // 内发光
    canvas.drawRect(
      rect,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-.1, -.2),
          radius: 1.05,
          colors: [
            RadioPalette.lamp.withValues(alpha: playing ? .34 : .22),
            RadioPalette.lamp.withValues(alpha: .06),
            Colors.transparent,
          ],
          stops: const [0, .55, 1],
        ).createShader(rect),
    );

    const pad = 14.0;
    final yBase = size.height * .62;
    final usable = size.width - pad * 2;

    // 刻度
    for (var i = 0; i <= 40; i++) {
      final t = i / 40;
      final x = pad + usable * t;
      final major = i % 5 == 0;
      final len = major ? 8.5 : 5.0;
      canvas.drawLine(
        Offset(x, yBase - len),
        Offset(x, yBase),
        Paint()
          ..color = RadioPalette.lampHot
              .withValues(alpha: major ? .72 : .38)
          ..strokeWidth = major ? 1.2 : .8,
      );
      if (i % 8 == 0) {
        const labels = ['53', '60', '70', '80', '90', '100', '120'];
        final text = labels[(i ~/ 8).clamp(0, labels.length - 1)];
        final tp = TextPainter(
          text: TextSpan(
            text: text,
            style: TextStyle(
              color: RadioPalette.lamp.withValues(alpha: .55),
              fontSize: 7.5,
              fontFamily: 'NotoSerifSC',
              letterSpacing: .3,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tp.paint(canvas, Offset(x - tp.width / 2, yBase + 2));
      }
    }

    // 指针
    final t = progress.clamp(0.0, 1.0);
    final nx = pad + usable * t;
    final glow = Paint()
      ..color = RadioPalette.lamp.withValues(alpha: playing ? .22 : .1)
      ..strokeWidth = 7
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(Offset(nx, 5), Offset(nx, size.height - 9), glow);
    canvas.drawLine(
      Offset(nx, 5),
      Offset(nx, size.height - 9),
      Paint()
        ..color = RadioPalette.ribbon
        ..strokeWidth = 2,
    );
    canvas.drawCircle(Offset(nx, 6),
        2.6, Paint()..color = RadioPalette.lampHot);

    // 玻璃斜向反光
    canvas.drawPath(
      Path()
        ..moveTo(size.width * .08, 0)
        ..lineTo(size.width * .22, 0)
        ..lineTo(size.width * .10, size.height)
        ..lineTo(0, size.height)
        ..close(),
      Paint()..color = Colors.white.withValues(alpha: .055),
    );
    canvas.restore();

    // 内嵌暗框
    canvas.drawRRect(
      rr.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = RadioPalette.woodDeep.withValues(alpha: .9),
    );
    canvas.drawRRect(
      rr.deflate(2),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = .7
        ..color = RadioPalette.brass.withValues(alpha: .28),
    );
  }

  @override
  bool shouldRepaint(covariant RadioDialPainter old) =>
      old.progress != progress || old.playing != playing;
}

/// 猫眼指示管：播放时绿色荧光随句子进度开合。
class MagicEyePainter extends CustomPainter {
  const MagicEyePainter({required this.value, required this.active});

  /// 0–1：荧光扇面开口。
  final double value;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2 - 3;

    // 黄铜外圈
    canvas.drawCircle(
      c,
      r + 2.2,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [RadioPalette.lampHot, RadioPalette.brass, RadioPalette.brassDark],
        ).createShader(Rect.fromCircle(center: c, radius: r + 2)),
    );
    canvas.drawCircle(c, r, Paint()..color = const Color(0xFF0C1A10));

    canvas.save();
    canvas.clipPath(Path()..addOval(Rect.fromCircle(center: c, radius: r)));
    // 绿色荧光底
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = RadialGradient(
          colors: [
            const Color(0xFF7CF2A0).withValues(alpha: active ? .88 : .30),
            const Color(0xFF1E8A4B).withValues(alpha: active ? .75 : .24),
            const Color(0xFF0B2A16).withValues(alpha: .9),
          ],
          stops: const [0, .62, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r)),
    );
    // 两侧暗影扇面（开口随 value 增大）
    final opening = .12 + value.clamp(0.0, 1.0) * .58;
    final shadow = Paint()
      ..color = const Color(0xFF04120A).withValues(alpha: .88)
      ..style = PaintingStyle.fill;
    for (final sign in [-1.0, 1.0]) {
      final start = -math.pi / 2 + sign * opening;
      final sweep = sign * (math.pi - opening * 2);
      final path = Path()
        ..moveTo(c.dx, c.dy)
        ..arcTo(Rect.fromCircle(center: c, radius: r + 1), start,
            sweep, false)
        ..close();
      canvas.drawPath(path, shadow);
    }
    // 中心十字细线
    canvas.drawLine(
      Offset(c.dx, c.dy - r),
      Offset(c.dx, c.dy + r),
      Paint()
        ..color = RadioPalette.lamp.withValues(alpha: .28)
        ..strokeWidth = .6,
    );
    canvas.restore();
    // 小反光点
    canvas.drawCircle(
      c + Offset(-r * .38, -r * .42),
      r * .16,
      Paint()..color = Colors.white.withValues(alpha: .35),
    );
  }

  @override
  bool shouldRepaint(covariant MagicEyePainter old) =>
      old.value != value || old.active != active;
}

/// 喇叭布纹：深棕织物 + 横向格栅槽。
class SpeakerClothPainter extends CustomPainter {
  const SpeakerClothPainter({required this.playing});

  final bool playing;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rr = RRect.fromRectAndRadius(rect, const Radius.circular(8));
    canvas.save();
    canvas.clipRRect(rr);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF3B2618), Color(0xFF22140C), Color(0xFF2E1C11)],
        ).createShader(rect),
    );

    // 编织纹：斜向细线
    final weave = Paint()
      ..color = RadioPalette.brass.withValues(alpha: .07)
      ..strokeWidth = .7;
    for (var x = -size.height; x < size.width; x += 5) {
      canvas.drawLine(Offset(x, 0), Offset(x + size.height, size.height), weave);
      canvas.drawLine(
          Offset(x + size.height, 0), Offset(x, size.height), weave);
    }

    // 横向格栅槽
    const rows = 2;
    const padX = 8.0;
    final gap = (size.height - 10) / rows;
    for (var row = 0; row < rows; row++) {
      final y = 5 + row * gap + gap * .5;
      var x = padX;
      while (x < size.width - padX - 10) {
        final len = math.min(18.0, size.width - padX - x);
        final slot = RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y - 2.0, len, 4.0), const Radius.circular(2));
        canvas.drawRRect(
          slot,
          Paint()
            ..color = (playing
                    ? RadioPalette.lamp
                    : RadioPalette.woodDeep)
                .withValues(alpha: playing ? .16 : .85),
        );
        canvas.drawRRect(
          slot,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = .7
            ..color = RadioPalette.brass.withValues(alpha: .20),
        );
        x += len + 7;
      }
    }
    canvas.restore();
    canvas.drawRRect(
      rr.deflate(.5),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.1
        ..color = RadioPalette.woodDeep.withValues(alpha: .75),
    );
  }

  @override
  bool shouldRepaint(covariant SpeakerClothPainter old) =>
      old.playing != playing;
}

/// 胶木旋钮：外圈滚花、黄铜轴心、一条指向刻度的白线。
class KnobPainter extends CustomPainter {
  const KnobPainter({required this.angle});

  /// 指针角度（弧度，0 = 朝上）。
  final double angle;

  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero);
    final r = math.min(size.width, size.height) / 2;

    // 投影
    canvas.drawCircle(
      c + const Offset(0, 2.5),
      r,
      Paint()..color = Colors.black.withValues(alpha: .45),
    );
    // 外圈滚花：一圈短刻线
    final knurl = Paint()
      ..color = RadioPalette.woodLight.withValues(alpha: .55)
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 36; i++) {
      final a = i * math.pi * 2 / 36;
      final p1 = c + Offset(math.cos(a), math.sin(a)) * (r - 4.5);
      final p2 = c + Offset(math.cos(a), math.sin(a)) * (r - 1.2);
      canvas.drawLine(p1, p2, knurl);
    }
    // 胶木盘
    canvas.drawCircle(
      c,
      r - 3,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.35, -.4),
          radius: 1.0,
          colors: [
            Color(0xFF4B3123),
            Color(0xFF24150E),
            Color(0xFF0E0806),
          ],
          stops: [0, .55, 1],
        ).createShader(Rect.fromCircle(center: c, radius: r - 3)),
    );
    canvas.drawCircle(
      c,
      r - 3,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1
        ..color = RadioPalette.brass.withValues(alpha: .28),
    );
    // 黄铜轴心帽
    canvas.drawCircle(
      c,
      r * .28,
      Paint()
        ..shader = const RadialGradient(
          center: Alignment(-.4, -.4),
          colors: [RadioPalette.lampHot, RadioPalette.brass, RadioPalette.brassDark],
        ).createShader(Rect.fromCircle(center: c, radius: r * .28)),
    );
    // 指针
    final dir = Offset(math.sin(angle), -math.cos(angle));
    canvas.drawLine(
      c + dir * (r * .32),
      c + dir * (r - 5),
      Paint()
        ..color = RadioPalette.lampHot
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );
    // 高光
    canvas.drawArc(
      Rect.fromCircle(center: c, radius: r - 8),
      -2.5,
      1.0,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..strokeCap = StrokeCap.round
        ..color = Colors.white.withValues(alpha: .14),
    );
  }

  @override
  bool shouldRepaint(covariant KnobPainter old) => old.angle != angle;
}
