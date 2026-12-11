import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/circle_widgets.dart';

/// Hidden after a duress PIN: the server kept them, but the screen must look as if it did not.
/// Keys are `circle:<id>`, `member:<circleId>:<userId>` and `emailOnly:<circleId>:<entryId>`.
final duressHiddenProvider = StateProvider<Set<String>>((ref) => {});

/// Loading, error with Retry, empty and data for one list.
class AsyncListSection extends StatelessWidget {
  final AsyncValue<List<Map<String, dynamic>>> value;
  final VoidCallback onRetry;
  final String errorText;
  final Widget empty;
  final Widget Function(List<Map<String, dynamic>> items) builder;

  const AsyncListSection({
    super.key,
    required this.value,
    required this.onRetry,
    required this.errorText,
    required this.empty,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    return value.when(
      skipLoadingOnRefresh: true,
      loading: () => const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => ErrorNotice(text: '$errorText $e', onRetry: onRetry),
      data: (items) => items.isEmpty ? empty : builder(items),
    );
  }
}

class ErrorNotice extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;

  const ErrorNotice({super.key, required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: AppTheme.cardDecoration(color: AppTokens.accentSoft),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.circleAlert, color: AppTokens.ink),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink))),
              ],
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(onPressed: onRetry, icon: const Icon(LucideIcons.rotateCcw), label: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}

/// A small label such as "Owner" or "You".
class Tag extends StatelessWidget {
  final String text;

  const Tag(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(color: AppTokens.mint, borderRadius: BorderRadius.circular(99)),
      child: Text(text, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: AppTokens.navy)),
    );
  }
}

/// Up to five overlapping initials, then "+N".
class AvatarStack extends StatelessWidget {
  final List<String> names;

  const AvatarStack({super.key, required this.names});

  @override
  Widget build(BuildContext context) {
    const size = 32.0;
    final shown = names.take(5).toList();
    return ExcludeSemantics(
      child: SizedBox(
        height: size,
        width: shown.isEmpty ? 0 : size + (shown.length - 1) * 22 + (names.length > 5 ? 34 : 0),
        child: Stack(
          children: [
            for (var i = 0; i < shown.length; i++)
              Positioned(left: i * 22.0, child: InitialAvatar(name: shown[i], size: size)),
            if (names.length > 5)
              Positioned(
                left: shown.length * 22.0 + 12,
                top: 7,
                child: Text('+${names.length - 5}', style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.navy)),
              ),
          ],
        ),
      ),
    );
  }
}

String memberCountText(int n) => n == 1 ? '1 member' : '$n members';
