import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_theme.dart';

enum BarTab { home, trip, circles, places }

/// Which tab a path belongs to, or null for pages outside the four tabs.
BarTab? barTabFor(String path) {
  if (path == '/home' || path == '/fake-call') return BarTab.home;
  if (path.startsWith('/start-trip') || path.startsWith('/live-trip') || path == '/checkin') return BarTab.trip;
  if (path.startsWith('/following') ||
      path.startsWith('/circle') ||
      path.startsWith('/family') ||
      path == '/notifications') {
    return BarTab.circles;
  }
  if (path.startsWith('/places')) return BarTab.places;
  return null;
}

/// The deep teal bar on every phone screen: Home, Trip, Circles, Places, then a crimson
/// SOS button, or Call 112 where SOS cannot be sent (signed out, or an SOS already running).
class AppBottomBar extends StatelessWidget {
  final String path;
  final bool signedIn;
  final bool tripActive;
  final GoRouter router;

  const AppBottomBar({
    super.key,
    required this.path,
    required this.signedIn,
    required this.tripActive,
    required this.router,
  });

  /// On the SOS screen the tabs act like Back, so only the PIN cancels a countdown.
  bool get _locked => path == '/sos-countdown';

  bool get _showsSos => signedIn && path != '/sos-countdown' && path != '/update';

  void _go(BuildContext context, BarTab tab) {
    if (_locked) {
      // The SOS screen decides, as it does for Back: blocked while the countdown runs,
      // Home once the SOS is sent or cancelled.
      router.routerDelegate.navigatorKey.currentState?.maybePop();
      return;
    }
    router.go(switch (tab) {
      BarTab.home => '/home',
      BarTab.trip => tripActive ? '/live-trip' : '/start-trip',
      BarTab.circles => '/circle',
      BarTab.places => '/places',
    });
  }

  @override
  Widget build(BuildContext context) {
    final current = barTabFor(path);
    final items = [
      (BarTab.home, 'Home', LucideIcons.house),
      (BarTab.trip, 'Trip', LucideIcons.arrowRightLeft),
      (BarTab.circles, 'Circles', LucideIcons.usersRound),
      (BarTab.places, 'Places', LucideIcons.mapPin),
    ];
    return Material(
      color: AppTokens.navy,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 64,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              children: [
                for (final (tab, label, icon) in items)
                  Expanded(
                    child: _Item(
                      label: label,
                      icon: icon,
                      selected: current == tab,
                      onTap: () => _go(context, tab),
                    ),
                  ),
                const SizedBox(width: 6),
                _showsSos
                    ? _Pill(
                        label: 'SOS',
                        semantics: 'Send SOS alert to your circle',
                        icon: LucideIcons.triangleAlert,
                        onTap: () => router.push('/sos-countdown'),
                      )
                    : _Pill(
                        label: 'Call 112',
                        semantics: 'Call 112, the emergency number',
                        icon: LucideIcons.phone,
                        onTap: () => launchUrl(Uri.parse('tel:112')),
                      ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Item extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _Item({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppTokens.navy : AppTokens.onNavyFaint;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: selected ? AppTokens.mintDeep : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 18, color: fg),
                const SizedBox(height: 2),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: fg),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  final String label;
  final String semantics;
  final IconData icon;
  final VoidCallback onTap;

  const _Pill({required this.label, required this.semantics, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: Material(
        color: AppTokens.sosRed,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: Colors.white),
                const SizedBox(width: 6),
                Text(label, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w700)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
