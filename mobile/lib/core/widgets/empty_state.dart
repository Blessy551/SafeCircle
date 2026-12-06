import 'dart:ui' show PathMetric;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';

/// Friendly placeholder: a small drawn scene of a route waiting to start.
class EmptyState extends ConsumerWidget {
  final String title;
  final String? body;
  final Widget? action;

  const EmptyState({super.key, required this.title, this.body, this.action});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
      decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
      child: Column(
        children: [
          const ExcludeSemantics(
            child: SizedBox(width: 180, height: 120, child: CustomPaint(painter: _IdleRoutePainter())),
          ),
          const SizedBox(height: 16),
          Text(title, textAlign: TextAlign.center, style: t.titleMedium),
          if (body != null) ...[
            const SizedBox(height: 6),
            Text(body!, textAlign: TextAlign.center, style: t.bodyMedium),
          ],
          if (action != null) ...[
            const SizedBox(height: 16),
            action!,
          ],
        ],
      ),
    );
  }
}

class _IdleRoutePainter extends CustomPainter {
  const _IdleRoutePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    canvas.drawCircle(c, size.height * 0.5, Paint()..color = AppTokens.mint.withValues(alpha: 0.6));
    canvas.drawCircle(c, size.height * 0.32, Paint()..color = AppTokens.mint);

    final a = Offset(size.width * 0.16, size.height * 0.78);
    final b = Offset(size.width * 0.82, size.height * 0.26);
    final route = Path()
      ..moveTo(a.dx, a.dy)
      ..cubicTo(size.width * 0.36, size.height * 0.2, size.width * 0.6, size.height * 0.9, b.dx, b.dy);
    final dash = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round
      ..color = AppTokens.navy.withValues(alpha: 0.35);
    for (final PathMetric m in route.computeMetrics()) {
      for (double d = 0; d < m.length; d += 12) {
        canvas.drawPath(m.extractPath(d, (d + 6).clamp(0, m.length)), dash);
      }
    }

    canvas.drawCircle(a, 8, Paint()..color = AppTokens.surface);
    canvas.drawCircle(
      a,
      8,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3
        ..color = AppTokens.navy,
    );
    canvas.drawCircle(b, 12, Paint()..color = AppTokens.accent);
    canvas.drawCircle(b, 4.5, Paint()..color = AppTokens.surface);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
