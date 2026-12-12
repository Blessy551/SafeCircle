import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// A headline with one word marked by a yellow highlighter stroke, like "Your trip starts Now".
/// The word stays in ink: yellow text on the pale page would be too faint to read.
class AccentHeadline extends StatelessWidget {
  final String lead;
  final String accent;

  const AccentHeadline({super.key, required this.lead, required this.accent});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.headlineMedium;
    return Semantics(
      label: '$lead $accent',
      excludeSemantics: true,
      child: Text.rich(
        TextSpan(
          style: style,
          children: [
            TextSpan(text: '$lead '),
            TextSpan(
              // Thin spaces give the highlight a little room on each side.
              text: '\u2009$accent\u2009',
              style: style?.copyWith(
                background: Paint()
                  ..color = AppTokens.accent
                  ..style = PaintingStyle.fill,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SectionTitle extends StatelessWidget {
  final String text;

  const SectionTitle(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 24, bottom: 12),
      child: Text(text, style: Theme.of(context).textTheme.titleLarge),
    );
  }
}

/// Soft tinted tile with a title, a short line and a large icon in the corner.
class FeatureTile extends StatelessWidget {
  final String title;
  final String? subtitle;
  final IconData icon;
  final VoidCallback onTap;
  final Color color;
  final double height;

  const FeatureTile({
    super.key,
    required this.title,
    required this.icon,
    required this.onTap,
    this.subtitle,
    this.color = AppTokens.mint,
    this.height = 150,
  });

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      label: title,
      child: Material(
        color: color,
        borderRadius: BorderRadius.circular(22),
        child: InkWell(
          borderRadius: BorderRadius.circular(22),
          onTap: onTap,
          // Grows when the title or subtitle wraps on a narrow tile.
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: height),
            child: Stack(
              children: [
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: const BoxDecoration(
                      color: AppTokens.surface,
                      shape: BoxShape.circle,
                    ),
                    child: Icon(icon, color: AppTokens.navy, size: 28),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(title, style: t.titleMedium),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Padding(
                          padding: const EdgeInsets.only(right: 40),
                          child: Text(
                            subtitle!,
                            style: t.bodyMedium?.copyWith(fontSize: 14, height: 1.35),
                          ),
                        ),
                      ],
                      // Room for the icon circle in the corner.
                      const SizedBox(height: 52),
                    ],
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

/// Yellow ring with an icon in the middle, used on navy hero cards.
class RingBadge extends StatelessWidget {
  final IconData icon;
  final double size;

  const RingBadge({super.key, required this.icon, this.size = 76});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: AppTokens.accent, width: 6),
      ),
      child: Icon(icon, color: Colors.white, size: size * 0.4),
    );
  }
}
