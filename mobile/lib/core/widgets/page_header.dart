import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../providers/family_providers.dart';
import '../theme/app_theme.dart';

/// Small spaced capitals above a title, like "LIVE MAP".
class Eyebrow extends StatelessWidget {
  final String text;
  final Color color;

  const Eyebrow(this.text, {super.key, this.color = AppTokens.inkMuted});

  @override
  Widget build(BuildContext context) {
    return Text(
      text.toUpperCase(),
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.6, color: color),
    );
  }
}

/// Top of a page: an eyebrow, a large title and the notifications bell.
class PageHeader extends StatelessWidget {
  final String eyebrow;
  final String title;

  const PageHeader({super.key, required this.eyebrow, required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 16, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Eyebrow(eyebrow, color: AppTokens.skyDeep),
                const SizedBox(height: 2),
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppFonts.heading(const TextStyle(
                      fontSize: 28,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                      color: AppTokens.ink,
                    )),
                  ),
                ),
              ],
            ),
          ),
          const NotificationBell(),
        ],
      ),
    );
  }
}

/// White rounded bell with a coral dot while anything is unread.
class NotificationBell extends ConsumerWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final unread = ref.watch(notificationsProvider).unread;
    return Semantics(
      button: true,
      label: unread > 0 ? 'Notifications, $unread unread' : 'Notifications',
      excludeSemantics: true,
      child: Material(
        color: AppTokens.surface,
        elevation: 4,
        shadowColor: AppTokens.shadow,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
          borderRadius: BorderRadius.circular(16),
          onTap: () => context.push('/notifications'),
          child: SizedBox(
            width: 52,
            height: 52,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Icon(LucideIcons.bell, color: AppTokens.navy, size: 22),
                if (unread > 0)
                  Positioned(
                    top: 11,
                    right: 12,
                    child: Container(
                      width: 9,
                      height: 9,
                      decoration: BoxDecoration(
                        color: AppTokens.sosCoral,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppTokens.surface, width: 1.5),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The soft tinted card under a page title: eyebrow, large heading and one line.
class IntroCard extends StatelessWidget {
  final String eyebrow;
  final String title;
  final String body;

  const IntroCard({super.key, required this.eyebrow, required this.title, required this.body});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFE2EDF1), Color(0xFFEAF1F4)],
        ),
        borderRadius: BorderRadius.circular(AppTokens.cardRadius),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Eyebrow(eyebrow),
          const SizedBox(height: 6),
          Text(
            title,
            style: AppFonts.heading(const TextStyle(fontSize: 26, height: 1.2, fontWeight: FontWeight.w600, color: AppTokens.ink)),
          ),
          const SizedBox(height: 8),
          Text(body, style: const TextStyle(fontSize: 15, height: 1.45, color: AppTokens.inkMuted)),
        ],
      ),
    );
  }
}

/// Coloured circle with initials. The colour is picked from the name so a person
/// keeps the same colour on every screen.
class InitialsAvatar extends StatelessWidget {
  final String name;
  final double size;
  final Color? ring;

  const InitialsAvatar({super.key, required this.name, this.size = 44, this.ring});

  static const _colours = [AppTokens.sosCoral, AppTokens.sky, AppTokens.accent, AppTokens.lilac, AppTokens.navy];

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
    // Navy text on the light fills, where white would be hard to read.
    final fg = bg == AppTokens.accent || bg == AppTokens.sky ? AppTokens.navy : Colors.white;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: bg,
        shape: BoxShape.circle,
        border: ring == null ? null : Border.all(color: ring!, width: 3),
      ),
      child: Text(
        initialsOf(name),
        style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: size * 0.36),
      ),
    );
  }
}
