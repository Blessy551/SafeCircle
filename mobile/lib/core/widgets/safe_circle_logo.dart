import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// The SafeCircle mark, the "woven ring" kolam: eight dots for the people who watch over her,
/// each enclosed by a woven line, a centre dot for her and a ring of small dots around it.
/// Below 32 px the line and the outer dots drop away and the small version (dots only) is
/// drawn, so it stays crisp. Geometry from the logo sheet, on a 48-unit grid.
class SafeCircleLogo extends StatelessWidget {
  final double size;

  /// The line and the eight dots.
  final Color color;

  /// The centre dot and the outer ring of small dots.
  final Color centre;

  const SafeCircleLogo({super.key, required this.size, this.color = AppTokens.navy, this.centre = AppTokens.accentDeep});

  /// Light on a dark (navy) background.
  const SafeCircleLogo.onDark({super.key, required this.size})
      : color = const Color(0xFFF6F1EA),
        centre = AppTokens.accent;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _LogoPainter(color: color, centre: centre, small: size < 32)),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  final Color color;
  final Color centre;
  final bool small;

  const _LogoPainter({required this.color, required this.centre, required this.small});

  static const _lineWidth = 1.4;

  static Offset _at(double r, double angle) => Offset(24 + r * math.cos(angle), 24 + r * math.sin(angle));

  static Path _curve(double Function(double) r, double from, double to, int steps) {
    final path = Path();
    for (var i = 0; i <= steps; i++) {
      final t = from + (to - from) * i / steps;
      final p = _at(r(t), t);
      i == 0 ? path.moveTo(p.dx, p.dy) : path.lineTo(p.dx, p.dy);
    }
    return path;
  }

  static double _a(double t) => 14 + 6 * math.cos(4 * t);
  static double _b(double t) => 14 - 6 * math.cos(4 * t);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48);
    final fill = Paint()..color = color;
    final inner = Paint()..color = centre;

    if (small) {
      for (var i = 0; i < 8; i++) {
        canvas.drawCircle(_at(16, i * math.pi / 4), 4.4, fill);
      }
      canvas.drawCircle(const Offset(24, 24), 7, inner);
      canvas.restore();
      return;
    }

    final line = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = _lineWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    // The weave: a gap is cut (cleared to transparent, so it works on any background) in one
    // line at each crossing, and the other line is drawn over it, alternating at each crossing.
    final gap = Paint()
      ..blendMode = BlendMode.clear
      ..style = PaintingStyle.stroke
      ..strokeWidth = _lineWidth + 1.6;
    canvas.saveLayer(const Rect.fromLTWH(0, 0, 48, 48), Paint());
    canvas.drawPath(_curve(_a, 0, 2 * math.pi, 240)..close(), line);
    canvas.drawPath(_curve(_b, 0, 2 * math.pi, 240)..close(), line);
    for (var k = 0; k < 8; k++) {
      final th = math.pi / 8 + k * math.pi / 4;
      final over = _curve(k.isOdd ? _a : _b, th - .16, th + .16, 20);
      canvas.drawPath(over, gap);
      canvas.drawPath(over, line);
    }
    canvas.restore();

    for (var i = 0; i < 8; i++) {
      canvas.drawCircle(_at(14, i * math.pi / 4), 2.3, fill);
    }
    canvas.drawCircle(const Offset(24, 24), 4.4, inner);
    for (var i = 0; i < 16; i++) {
      canvas.drawCircle(_at(22.2, math.pi / 16 + i * math.pi / 8), .9, inner);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LogoPainter old) => old.color != color || old.centre != centre || old.small != small;
}
