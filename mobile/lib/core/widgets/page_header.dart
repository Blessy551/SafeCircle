import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../providers/family_providers.dart';
import '../theme/app_theme.dart';

/// Small spaced capitals above a title, like "TRIP PLANNER".
class Eyebrow extends StatelessWidget {
  final String text;
  final Color color;

  const Eyebrow(this.text, {super.key, this.color = AppTokens.inkMuted});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: AppFonts.heading(TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 1.4, color: color)),
    );
  }
}

/// The kolam: a diamond of dots threaded with small loops, in the corner of title cards
/// and in the logo.
class KolamMotif extends StatelessWidget {
  final double size;
  final Color color;

  const KolamMotif({super.key, this.size = 44, this.color = Colors.white});

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(width: size, height: size, child: CustomPaint(painter: _KolamPainter(color))),
    );
  }
}

class _KolamPainter extends CustomPainter {
  final Color color;

  const _KolamPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final step = size.width / 6;
    final dot = Paint()..color = color;
    final loop = Paint()
      ..color = color.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1, size.width / 34);
    canvas.save();
    canvas.translate(c.dx, c.dy);
    canvas.rotate(math.pi / 4);
    // A 3 x 3 grid of dots, each ringed, with loops joining neighbours.
    for (var i = -1; i <= 1; i++) {
      for (var j = -1; j <= 1; j++) {
        final p = Offset(i * step, j * step);
        canvas.drawCircle(p, size.width / 28, dot);
        canvas.drawCircle(p, step * 0.42, loop);
      }
    }
    final outer = RRect.fromRectAndRadius(
      Rect.fromCenter(center: Offset.zero, width: step * 3.1, height: step * 3.1),
      Radius.circular(step * 0.7),
    );
    canvas.drawRRect(outer, loop);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _KolamPainter oldDelegate) => oldDelegate.color != color;
}

/// The coloured title card at the top of a screen: eyebrow, serif title, a line of
/// text and the kolam in the corner.
class HeroCard extends StatelessWidget {
  final HeroTone tone;
  final String eyebrow;
  final String title;
  final String? body;
  final Widget? leading;
  final Widget? child;
  final double titleSize;

  const HeroCard({
    super.key,
    this.tone = HeroTone.teal,
    required this.eyebrow,
    required this.title,
    this.body,
    this.leading,
    this.child,
    this.titleSize = 30,
  });

  @override
  Widget build(BuildContext context) {
    final light = AppTheme.heroIsLight(tone);
    final fg = light ? AppTokens.ink : Colors.white;
    final muted = light ? AppTokens.ink.withValues(alpha: 0.75) : AppTokens.onNavyMuted;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 16, 16, 18),
      decoration: AppTheme.heroDecoration(tone),
      child: Stack(
        children: [
          Positioned(top: 0, right: 0, child: KolamMotif(color: light ? AppTokens.navy : Colors.white)),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 56),
                child: Row(
                  children: [
                    if (leading != null) ...[leading!, const SizedBox(width: 6)],
                    Flexible(child: Eyebrow(eyebrow, color: fg)),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(right: 40),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: AppFonts.display(TextStyle(
                      fontSize: titleSize,
                      height: 1.08,
                      fontWeight: FontWeight.w600,
                      color: fg,
                    )),
                  ),
                ),
              ),
              if (body != null) ...[
                const SizedBox(height: 8),
                Text(body!, style: AppFonts.body(TextStyle(fontSize: 13.5, height: 1.4, color: muted))),
              ],
              if (child != null) ...[const SizedBox(height: 14), child!],
            ],
          ),
        ],
      ),
    );
  }
}

/// Older name for the title card; teal by default.
class IntroCard extends HeroCard {
  const IntroCard({super.key, super.tone, required super.eyebrow, required super.title, required String body})
      : super(body: body);
}

/// Soft mint note with a bold first line, like "Before your first trip".
class NoteCard extends StatelessWidget {
  final String title;
  final String? body;
  final Color color;

  const NoteCard({super.key, required this.title, this.body, this.color = AppTokens.mint});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTokens.ink)),
          if (body != null) ...[
            const SizedBox(height: 3),
            Text(body!, style: const TextStyle(fontSize: 13, height: 1.4, color: AppTokens.inkMuted)),
          ],
        ],
      ),
    );
  }
}

/// A plain section heading inside a page, like "Your PINs".
class SectionLabel extends StatelessWidget {
  final String text;

  const SectionLabel(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Semantics(
        header: true,
        child: Text(text, style: AppFonts.heading(const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTokens.ink))),
      ),
    );
  }
}

class _PinPainter extends CustomPainter {
  const _PinPainter();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 48);
    final outline = Path()
      ..moveTo(24, 38)
      ..quadraticBezierTo(12, 28, 12, 21)
      ..cubicTo(12, 5, 36, 5, 36, 21)
      ..quadraticBezierTo(36, 28, 24, 38)
      ..close();
    canvas.drawPath(outline, Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = Colors.white);
    canvas.drawCircle(const Offset(24, 21), 5, Paint()..color = AppTokens.accent);
  }

  @override
  bool shouldRepaint(_PinPainter oldDelegate) => false;
}

class BrandMark extends StatelessWidget {
  final double size;

  const BrandMark({super.key, this.size = 30});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: const BoxDecoration(color: AppTokens.navy, shape: BoxShape.circle),
      child: CustomPaint(size: Size.square(size), painter: const _PinPainter()),
    );
  }
}

/// "Alerts" pill with a bell, filled amber while anything is unread.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(notificationsProvider).unread;
    return Semantics(
      button: true,
      label: unread > 0 ? 'Alerts, $unread unread' : 'Alerts',
      excludeSemantics: true,
      child: Material(
        color: unread > 0 ? AppTokens.accent : AppTokens.surface,
        shape: const StadiumBorder(side: BorderSide(color: AppTokens.line)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => context.push('/notifications'),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(LucideIcons.bell, color: AppTokens.navy, size: 16),
                const SizedBox(width: 6),
                Text(
                  unread > 0 ? 'Alerts $unread' : 'Alerts',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTokens.ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Square icon tile used in lists: a person, a place, a circle.
class IconTile extends StatelessWidget {
  final IconData icon;
  final Color color;
  final double size;

  const IconTile({super.key, required this.icon, this.color = AppTokens.mint, this.size = 36});

  @override
  Widget build(BuildContext context) {
    final dark = color == AppTokens.navy || color == AppTokens.sky || color == AppTokens.lilac || color == AppTokens.sosRed;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(size * 0.28)),
      child: Icon(icon, size: size * 0.5, color: dark ? Colors.white : AppTokens.navy),
    );
  }
}

/// Initials in a square tile. The colour is picked from the name so a person keeps the
/// same colour everywhere.
class InitialsAvatar extends StatelessWidget {
  final String name;
  final double size;
  final Color? ring;

  const InitialsAvatar({super.key, required this.name, this.size = 40, this.ring});

  static const _colours = [AppTokens.navy, AppTokens.coffee, AppTokens.sky, AppTokens.accent];

  static Color colourFor(String name) {
    var h = 0;
    for (final c in name.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return _colours[h % _colours.length];
  }

  static String initialsOf(String name) {
    final parts = name.trim().split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2);
    return parts.map((w) => w[0].toUpperCase()).join();
  }

  @override
  Widget build(BuildContext context) {
    final bg = colourFor(name);
    final fg = bg == AppTokens.accent ? AppTokens.navy : Colors.white;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(size * 0.28),
        border: ring == null ? null : Border.all(color: ring!, width: 2),
      ),
      child: Text(
        initialsOf(name),
        style: TextStyle(color: fg, fontWeight: FontWeight.w700, fontSize: size * 0.36),
      ),
    );
  }
}

/// A white list row with a hairline border: icon, title, subtitle and an action on the right.
class ListRowCard extends StatelessWidget {
  final Widget leading;
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onTap;
  final String? semanticsLabel;

  const ListRowCard({
    super.key,
    required this.leading,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onTap,
    this.semanticsLabel,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: onTap != null,
      label: semanticsLabel,
      child: Material(
        color: AppTokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: AppTokens.line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                leading,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTokens.ink)),
                      if (subtitle != null && subtitle!.isNotEmpty)
                        Text(subtitle!, style: const TextStyle(fontSize: 12.5, color: AppTokens.inkMuted)),
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 8), trailing!],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
