import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

/// Settings: where the navigation pill floats on phones. The change shows at once, and the
/// page slides over to make room for the pill.
class NavSidePicker extends ConsumerWidget {
  const NavSidePicker({super.key});

  static const _options = [
    (NavSide.bottom, 'Bottom', 'The bar floats across the bottom.'),
    (NavSide.left, 'Left side', 'For left-handed use. Tabs and SOS sit under your left thumb.'),
    (NavSide.right, 'Right side', 'For right-handed use. Tabs and SOS sit under your right thumb.'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final side = ref.watch(navSideProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Navigation bar', style: Theme.of(context).textTheme.titleLarge),
        const SizedBox(height: 4),
        const Text('Put the bar where your thumb rests. SOS always moves with it. This only changes phones.'),
        const SizedBox(height: 12),
        for (final (value, title, text) in _options) ...[
          _Option(
            side: value,
            title: title,
            text: text,
            selected: side == value,
            onTap: () => ref.read(navSideProvider.notifier).state = value,
          ),
          if (value != NavSide.right) const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _Option extends StatelessWidget {
  final NavSide side;
  final String title;
  final String text;
  final bool selected;
  final VoidCallback onTap;

  const _Option({
    required this.side,
    required this.title,
    required this.text,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 200);
    return Semantics(
      inMutuallyExclusiveGroup: true,
      checked: selected,
      button: true,
      label: '$title. $text',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: duration,
        decoration: BoxDecoration(
          color: selected ? AppTokens.accentSoft : AppTokens.surface,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: selected ? AppTokens.navy : AppTokens.line, width: 2),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  _Preview(side: side),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppTokens.ink)),
                        const SizedBox(height: 3),
                        Text(text, style: const TextStyle(fontSize: 13, height: 1.35, color: AppTokens.inkMuted)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  _Dot(selected: selected, duration: duration),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A tiny phone showing where the pill goes.
class _Preview extends StatelessWidget {
  final NavSide side;

  const _Preview({required this.side});

  @override
  Widget build(BuildContext context) {
    const pill = BoxDecoration(color: AppTokens.navy, borderRadius: BorderRadius.all(Radius.circular(6)));
    const sos = BoxDecoration(color: AppTokens.sosRed, shape: BoxShape.circle);
    return Container(
      width: 40,
      height: 66,
      decoration: BoxDecoration(
        color: AppTokens.background,
        borderRadius: BorderRadius.circular(9),
        border: Border.all(color: AppTokens.mist, width: 1.5),
      ),
      child: Stack(
        children: switch (side) {
          NavSide.bottom => [
              Positioned(left: 4, right: 4, bottom: 4, height: 10, child: Container(decoration: pill)),
              Positioned(left: 15, bottom: 5, width: 8, height: 8, child: Container(decoration: sos)),
            ],
          NavSide.left || NavSide.right => [
              Positioned(
                left: side == NavSide.left ? 3 : null,
                right: side == NavSide.right ? 3 : null,
                bottom: 4,
                width: 9,
                height: 32,
                child: Container(decoration: pill),
              ),
              Positioned(
                left: side == NavSide.left ? 3.5 : null,
                right: side == NavSide.right ? 3.5 : null,
                bottom: 4.5,
                width: 8,
                height: 8,
                child: Container(decoration: sos),
              ),
            ],
        },
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final bool selected;
  final Duration duration;

  const _Dot({required this.selected, required this.duration});

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: duration,
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: selected ? AppTokens.navy : AppTokens.mist, width: 2),
      ),
      alignment: Alignment.center,
      child: AnimatedContainer(
        duration: duration,
        width: selected ? 10 : 0,
        height: selected ? 10 : 0,
        decoration: const BoxDecoration(color: AppTokens.navy, shape: BoxShape.circle),
      ),
    );
  }
}
