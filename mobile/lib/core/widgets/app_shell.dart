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
          color: AppTokens.butter,
          border: Border(top: BorderSide(color: AppTokens.deepBrown, width: 2)),
        ),
        child: NavigationBar(
          backgroundColor: AppTokens.butter,
          indicatorColor: AppTokens.lightGreen,
          selectedIndex: currentIndex,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          onDestinationSelected: (index) {
            switch (index) {
              case 0:
                context.go('/home');
                break;
              case 1:
                context.go('/circle');
                break;
              case 2:
                context.go('/places');
                break;
              case 3:
                context.go('/settings');
                break;
            }
          },
          destinations: [
            NavigationDestination(
              icon: const Icon(LucideIcons.home),
              label: s.navHome,
            ),
            NavigationDestination(
              icon: const Icon(LucideIcons.users),
              label: s.navCircle,
            ),
            NavigationDestination(
              icon: const Icon(LucideIcons.mapPin),
              label: s.navPlaces,
            ),
            NavigationDestination(
              icon: const Icon(LucideIcons.settings),
              label: s.navSettings,
            ),
          ],
        ),
      ),
    );
  }
}
