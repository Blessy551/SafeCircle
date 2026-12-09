import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';

/// Invites to join someone else's circle, and the circles you already share with others.
/// Joining is mutual: once you accept, you and the owner see each other's trips.
class SharedCirclesPanel extends ConsumerStatefulWidget {
  const SharedCirclesPanel({super.key});

  @override
  ConsumerState<SharedCirclesPanel> createState() => _SharedCirclesPanelState();
}

class _SharedCirclesPanelState extends ConsumerState<SharedCirclesPanel> {
  String? _busyId;
  String? _error;

  void _refreshAll() {
    ref.invalidate(circleInvitesProvider);
    ref.invalidate(sharedCirclesProvider);
    ref.invalidate(familyStatusProvider);
    ref.invalidate(tripActivityProvider);
  }

  Future<void> _run(String id, Future<void> Function() action, String? done) async {
    setState(() {
      _busyId = id;
      _error = null;
    });
    try {
      await action();
      _refreshAll();
      if (done != null && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
      // The invite may have been withdrawn, so show the current list.
      _refreshAll();
    } finally {
      if (mounted) setState(() => _busyId = null);
    }
  }

  Future<void> _accept(Map<String, dynamic> invite) => _run(
        invite['id'] as String,
        () => ref.read(apiClientProvider).request('POST', '/circles/invites/${invite['id']}/accept'),
        'You joined ${invite['circleName']}.',
      );

  Future<void> _decline(Map<String, dynamic> invite) => _run(
        invite['id'] as String,
        () => ref.read(apiClientProvider).request('POST', '/circles/invites/${invite['id']}/decline'),
        null,
      );

  Future<void> _leave(Map<String, dynamic> circle) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Leave ${circle['name']}?'),
        content: Text('You and ${circle['ownerName']} will stop seeing each other\'s trips through this circle.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Stay')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Leave')),
        ],
      ),
    );
    if (ok != true) return;
    await _run(
      circle['id'] as String,
      () => ref.read(apiClientProvider).request('POST', '/circles/${circle['id']}/leave'),
      'You left ${circle['name']}.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final highContrast = ref.watch(highContrastProvider);
    final invites = ref.watch(circleInvitesProvider).valueOrNull ?? const [];
    final shared = ref.watch(sharedCirclesProvider).valueOrNull ?? const [];
    if (invites.isEmpty && shared.isEmpty && _error == null) return const SizedBox.shrink();

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Container(
        padding: const EdgeInsets.all(20),
        decoration: AppTheme.cardDecoration(highContrast: highContrast),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_error != null) ...[
              Semantics(liveRegion: true, child: Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700))),
              const SizedBox(height: 12),
            ],
            if (invites.isNotEmpty) ...[
              Text('Circle invites', style: t.titleLarge),
              const SizedBox(height: 4),
              Text('Joining lets you and the owner see each other\'s trips.', style: t.bodyMedium),
              const SizedBox(height: 12),
              for (final invite in invites)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${invite['inviterName']} added you to ${invite['circleName']}',
                        style: t.titleMedium?.copyWith(fontSize: 16),
                      ),
                      ElevatedButton(
                        onPressed: _busyId == null ? () => _accept(invite) : null,
                        child: _busyId == invite['id']
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Text('Accept'),
                      ),
                      OutlinedButton(
                        onPressed: _busyId == null ? () => _decline(invite) : null,
                        child: const Text('Decline'),
                      ),
                    ],
                  ),
                ),
            ],
            if (invites.isNotEmpty && shared.isNotEmpty) const Divider(height: 24),
            if (shared.isNotEmpty) ...[
              Text('Circles you share', style: t.titleLarge),
              const SizedBox(height: 12),
              for (final circle in shared)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(LucideIcons.users, size: 20, color: AppTokens.navy),
                          const SizedBox(width: 8),
                          Expanded(child: Text(circle['name'] as String, style: t.titleMedium?.copyWith(fontSize: 16))),
                          TextButton(
                            onPressed: _busyId == null ? () => _leave(circle) : null,
                            child: const Text('Leave'),
                          ),
                        ],
                      ),
                      Text(
                        [
                          for (final m in circle['members'] as List)
                            (m as Map)['isYou'] == true ? 'You' : m['name'] as String,
                        ].join(', '),
                        style: t.bodyMedium?.copyWith(fontSize: 14),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
