import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import 'sos_button.dart';

class AppShell extends ConsumerWidget {
  final Widget child;
  final int currentIndex;
  final bool showSosFab;

  const AppShell({
    super.key,
    required this.child,
    required this.currentIndex,
    this.showSosFab = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);

    return Scaffold(
      body: child,
      floatingActionButton: showSosFab
          ? SosButton(onPressed: () => context.push('/sos-countdown'))
          : null,
      floatingActionButtonLocation: FloatingActionButtonLocation.centerDocked,
      bottomNavigationBar: Container(
        decoration: const BoxDecoration(
          color: AppTokens.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [
            BoxShadow(color: AppTokens.shadow, offset: Offset(0, -6), blurRadius: 24),
          ],
        ),
        child: ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
          child: NavigationBar(
            backgroundColor: AppTokens.surface,
            surfaceTintColor: Colors.transparent,
            indicatorColor: AppTokens.mint,
            selectedIndex: currentIndex,
            labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
            onDestinationSelected: (index) {
              const paths = ['/home', '/circle', '/places', '/settings'];
              context.go(paths[index]);
            },
            destinations: [
              NavigationDestination(
                icon: const Icon(LucideIcons.layoutGrid, color: AppTokens.inkMuted),
                selectedIcon: const Icon(LucideIcons.layoutGrid, color: AppTokens.navy),
                label: s.navHome,
              ),
              NavigationDestination(
                icon: const Icon(LucideIcons.users, color: AppTokens.inkMuted),
                selectedIcon: const Icon(LucideIcons.users, color: AppTokens.navy),
                label: s.navCircle,
              ),
              NavigationDestination(
                icon: const Icon(LucideIcons.mapPin, color: AppTokens.inkMuted),
                selectedIcon: const Icon(LucideIcons.mapPin, color: AppTokens.navy),
                label: s.navPlaces,
              ),
              NavigationDestination(
                icon: const Icon(LucideIcons.settings, color: AppTokens.inkMuted),
                selectedIcon: const Icon(LucideIcons.settings, color: AppTokens.navy),
                label: s.navSettings,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
