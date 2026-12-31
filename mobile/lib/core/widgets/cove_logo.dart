import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// The Cove mark: a shell of five ribs, you in the middle with your circle around you.
/// Drawn on a 100-unit grid; the same shapes are in web/safecircle.svg.
class CoveLogo extends StatelessWidget {
  final double size;

  /// The circle: the four outer ribs and the base of the shell.
  final Color color;

  /// You: the middle rib.
  final Color centre;

  const CoveLogo({super.key, required this.size, this.color = AppTokens.navy, this.centre = AppTokens.accent});

  /// Light on a dark (navy) background.
  const CoveLogo.onDark({super.key, required this.size})
      : color = AppTokens.background,
        centre = AppTokens.accent;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox.square(
        dimension: size,
        child: CustomPaint(painter: _LogoPainter(color: color, centre: centre)),
      ),
    );
  }
}

class _LogoPainter extends CustomPainter {
  final Color color;
  final Color centre;

  const _LogoPainter({required this.color, required this.centre});

  /// Angle from upright in degrees, distance from the base to the tip's centre, tip radius.
  static const _ribs = [(-50, 54.0, 11.6), (-25, 61.0, 11.6), (0, 64.0, 11.9), (25, 61.0, 11.6), (50, 54.0, 11.6)];

  /// Where each rib starts, measured from the base, and its radius there.
  static const _footDistance = 14.0;
  static const _footRadius = 2.4;

  /// A rib pointing straight up from the origin: a narrow foot widening to a round tip.
  static Path _rib(double length, double tipRadius) {
    final lean = math.asin((tipRadius - _footRadius) / (length - _footDistance));
    final c = math.cos(lean), s = math.sin(lean);
    final foot = Offset(_footRadius * c, -_footDistance - _footRadius * s);
    final tip = Offset(tipRadius * c, -length - tipRadius * s);
    return Path()
      ..moveTo(-foot.dx, foot.dy)
      ..lineTo(-tip.dx, tip.dy)
      ..arcToPoint(tip, radius: Radius.circular(tipRadius), largeArc: true)
      ..lineTo(foot.dx, foot.dy)
      ..arcToPoint(Offset(-foot.dx, foot.dy), radius: const Radius.circular(_footRadius))
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    final outer = Paint()..color = color;
    final middle = Paint()..color = centre;
    canvas.save();
    canvas.scale(size.width / 100);
    // The base of the shell, slightly inset so the whole mark sits centred in its square.
    canvas.translate(50, 79.1);
    canvas.scale(0.84);
    for (final (angle, length, tipRadius) in _ribs) {
      canvas.save();
      canvas.rotate(angle * math.pi / 180);
      canvas.drawPath(_rib(length, tipRadius), angle == 0 ? middle : outer);
      canvas.restore();
    }
    canvas.drawCircle(Offset.zero, 7.5, outer);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _LogoPainter old) => old.color != color || old.centre != centre;
}
