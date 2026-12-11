import 'package:flutter/material.dart';
import '../../core/navigation/go_home.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});

  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsScreenState();
}

class _NotificationsScreenState extends ConsumerState<NotificationsScreen> {
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final n = ref.read(notificationsProvider.notifier);
      await n.refresh();
      if (mounted) setState(() => _loading = false);
      await n.markAllRead();
    });
  }

  @override
  Widget build(BuildContext context) {
    final items = ref.watch(notificationsProvider).items;
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        leading: const BackHomeButton(),
        title: const Text('Notifications'),
        actions: [
          TextButton.icon(
            onPressed: () => context.go('/following'),
            icon: const Icon(LucideIcons.route),
            label: const Text('Following'),
          ),
        ],
      ),
      body: SafeArea(
        child: items.isEmpty && _loading
            ? const Center(child: CircularProgressIndicator(color: AppTokens.navy))
            : items.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(20),
                child: Text(
                  'Nothing yet. You will see a notice here when someone shares a trip with your circles.',
                  style: t.bodyMedium,
                ),
              )
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                itemCount: items.length,
                separatorBuilder: (_, __) => const SizedBox(height: 10),
                itemBuilder: (context, i) {
                  final n = items[i];
                  final sos = n['kind'] == 'sos';
                  final icon = switch (n['kind']) {
                    'sos' => LucideIcons.siren,
                    'missed_checkin' => LucideIcons.bellRing,
                    'arrived' => LucideIcons.badgeCheck,
                    'on_the_way' || 'contact_checking' || 'contact_reached' => LucideIcons.users,
                    'circle_invite' || 'circle_joined' || 'circle_left' => LucideIcons.users,
                    _ => LucideIcons.navigation,
                  };
                  return Material(
                    color: n['read'] == true ? AppTokens.surface : AppTokens.mint,
                    borderRadius: BorderRadius.circular(20),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(20),
                      onTap: () => n['kind'].toString().startsWith('circle_')
                          ? context.go('/circle')
                          : context.push('/family/person/${n['fromUserId']}'),
                      child: Padding(
                        padding: const EdgeInsets.all(14),
                        child: Row(
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: const BoxDecoration(color: AppTokens.surface, shape: BoxShape.circle),
                              child: Icon(icon, color: sos ? AppTokens.sosRed : AppTokens.navy),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(n['text'] as String, style: t.titleMedium?.copyWith(fontSize: 16)),
                                  Text(agoText(n['createdAt'] as String?), style: t.bodyMedium?.copyWith(fontSize: 14)),
                                ],
                              ),
                            ),
                            const Icon(LucideIcons.chevronRight, color: AppTokens.navy),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}
