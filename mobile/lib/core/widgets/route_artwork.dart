import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// A flat illustration in the app palette: a sky, a low sun, mist hills, a navy skyline with
/// lit windows and a dashed yellow route ending at a pin. Decorative only.
class RouteArtwork extends StatelessWidget {
  const RouteArtwork({super.key});

  @override
  Widget build(BuildContext context) {
    return const ExcludeSemantics(
      child: RepaintBoundary(child: CustomPaint(painter: _RouteArtworkPainter(), size: Size.infinite)),
    );
  }
}

class _RouteArtworkPainter extends CustomPainter {
  const _RouteArtworkPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    if (w <= 0 || h <= 0) return;

    // Sky.
    canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [AppTokens.mintDeep, AppTokens.mint],
        ).createShader(Offset.zero & size),
    );

    // Sun, low on the right.
    canvas.drawCircle(Offset(w * 0.80, h * 0.30), h * 0.16, Paint()..color = AppTokens.accent);

    // Mist hills behind the city.
    final hills = Path()
      ..moveTo(0, h * 0.62)
      ..quadraticBezierTo(w * 0.22, h * 0.44, w * 0.45, h * 0.58)
      ..quadraticBezierTo(w * 0.70, h * 0.72, w, h * 0.50)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(hills, Paint()..color = AppTokens.mist);

    // Skyline: building heights as fractions of the card height.
    const heights = [0.30, 0.46, 0.36, 0.58, 0.40, 0.50, 0.32, 0.44, 0.28, 0.52, 0.38];
    final unit = w / heights.length;
    final building = Paint()..color = AppTokens.navy;
    final window = Paint()..color = AppTokens.accent.withValues(alpha: 0.9);
    final windowOff = Paint()..color = AppTokens.sky.withValues(alpha: 0.55);
    for (var i = 0; i < heights.length; i++) {
      final left = i * unit + unit * 0.08;
      final width = unit * 0.84;
      final top = h - h * heights[i];
      canvas.drawRRect(
        RRect.fromRectAndCorners(
          Rect.fromLTWH(left, top, width, h - top),
          topLeft: const Radius.circular(3),
          topRight: const Radius.circular(3),
        ),
        building,
      );
      // Two columns of small windows, some lit.
      final win = (width * 0.22).clamp(2.0, 7.0);
      for (var row = 0; top + 8 + row * (win + 6) < h - 10; row++) {
        for (var col = 0; col < 2; col++) {
          final lit = (i * 3 + row * 2 + col) % 4 == 0;
          canvas.drawRect(
            Rect.fromLTWH(left + width * (col == 0 ? 0.22 : 0.58), top + 8 + row * (win + 6), win, win),
            lit ? window : windowOff,
          );
        }
      }
    }

    // Dashed route from the street up to a pin above the skyline.
    final route = Path()
      ..moveTo(w * 0.06, h * 0.96)
      ..cubicTo(w * 0.30, h * 0.70, w * 0.38, h * 0.30, w * 0.62, h * 0.22);
    final dash = Paint()
      ..color = AppTokens.accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (final metric in route.computeMetrics()) {
      for (double d = 0; d < metric.length; d += 12) {
        canvas.drawPath(metric.extractPath(d, d + 6), dash);
      }
    }

    // Pin.
    final pin = Offset(w * 0.62, h * 0.22);
    final r = h * 0.075;
    final pinPath = Path()
      ..moveTo(pin.dx, pin.dy + r * 2.1)
      ..quadraticBezierTo(pin.dx - r * 1.3, pin.dy + r * 0.6, pin.dx - r, pin.dy)
      ..arcToPoint(Offset(pin.dx + r, pin.dy), radius: Radius.circular(r))
      ..quadraticBezierTo(pin.dx + r * 1.3, pin.dy + r * 0.6, pin.dx, pin.dy + r * 2.1)
      ..close();
    canvas.drawPath(pinPath, Paint()..color = AppTokens.navy);
    canvas.drawCircle(pin, r * 0.45, Paint()..color = AppTokens.accent);
  }

  @override
  bool shouldRepaint(_RouteArtworkPainter oldDelegate) => false;
}
