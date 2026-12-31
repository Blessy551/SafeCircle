import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// The Cove mark (placeholder until the final logo arrives): a "C" shaped like a sheltered bay,
/// with one person safe inside it above the water. Below 32 px the wave drops away so the
/// mark stays crisp. Drawn on a 48-unit grid; the same shapes are in web/safecircle.svg.
class CoveLogo extends StatelessWidget {
  final double size;

  /// The bay.
  final Color color;

  /// The person and the water.
  final Color centre;

  const CoveLogo({super.key, required this.size, this.color = AppTokens.navy, this.centre = AppTokens.accentDeep});

  /// Light on a dark (navy) background.
  const CoveLogo.onDark({super.key, required this.size})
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

  static const _centre = Offset(24, 24);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 48);
    final bay = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final inner = Paint()..color = centre;

    // The gap faces right, 90 degrees wide.
    canvas.drawArc(Rect.fromCircle(center: _centre, radius: 17), math.pi / 4, math.pi * 1.5, false, bay);
    if (small) {
      canvas.drawCircle(_centre, 6, inner);
    } else {
      canvas.drawCircle(const Offset(25, 18.5), 4.6, inner);
      final water = Path()
        ..moveTo(16.5, 29)
        ..relativeQuadraticBezierTo(3.75, -4, 7.5, 0)
        ..relativeQuadraticBezierTo(3.75, 4, 7.5, 0)
        ..relativeQuadraticBezierTo(3.75, -4, 7.5, 0);
      canvas.drawPath(
        water,
        Paint()
          ..color = centre
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LogoPainter old) => old.color != color || old.centre != centre || old.small != small;
}
