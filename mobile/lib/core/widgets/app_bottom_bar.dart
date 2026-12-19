import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../features/onboarding/tour_anchor.dart';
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

/// The Space Cadet bar on every phone screen: Home and Trip on the left, a centered
/// Caput Mortuum SOS circle (or white Call 112 when SOS cannot be sent), then
/// Circles and Places on the right.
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

  /// The welcome pages show only the emergency circle, with no tabs to wander off to.
  bool get _emergencyOnly => path == '/welcome';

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
    final leftItems = [
      (BarTab.home, 'Home', LucideIcons.house),
      (BarTab.trip, 'Trip', LucideIcons.navigation),
    ];
    final rightItems = [
      (BarTab.circles, 'Circles', LucideIcons.usersRound),
      (BarTab.places, 'Places', LucideIcons.mapPin),
    ];

    Widget navItem((BarTab, String, IconData) item) {
      final (tab, label, icon) = item;
      return Expanded(
        child: TourAnchor(
          stop: switch (tab) {
            BarTab.home => TourStop.home,
            BarTab.trip => TourStop.trip,
            BarTab.circles => TourStop.circles,
            BarTab.places => TourStop.places,
          },
          child: _Item(
            label: label,
            icon: icon,
            selected: current == tab,
            onTap: () => _go(context, tab),
          ),
        ),
      );
    }

    return Material(
      color: _emergencyOnly ? AppTokens.background : AppTokens.navy,
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 66,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (!_emergencyOnly)
                  for (final item in leftItems) navItem(item),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: _showsSos
                      ? _CenterCircle(
                          label: 'SOS',
                          semantics: 'Send SOS alert to your circle',
                          fill: AppTokens.sosRed,
                          foreground: Colors.white,
                          border: Colors.white,
                          anchor: TourStop.sos,
                          onTap: () => router.push('/sos-countdown'),
                        )
                      : _CenterCircle(
                          label: 'Call\n112',
                          semantics: 'Call 112, the emergency number',
                          fill: Colors.white,
                          foreground: AppTokens.sosRed,
                          border: AppTokens.sosRed,
                          compactText: true,
                          onTap: () => launchUrl(Uri.parse('tel:112')),
                        ),
                ),
                if (!_emergencyOnly)
                  for (final item in rightItems) navItem(item),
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
    final fg = selected ? Colors.white : AppTokens.onNavyFaint;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2),
        child: Material(
          color: selected ? AppTokens.navyLight : Colors.transparent,
          borderRadius: BorderRadius.circular(12),
          child: InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: onTap,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 19, color: selected ? AppTokens.accent : fg),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    color: fg,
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

class _CenterCircle extends StatelessWidget {
  final String label;
  final String semantics;
  final Color fill;
  final Color foreground;
  final Color border;
  final bool compactText;
  final VoidCallback onTap;

  /// Set on the SOS circle so the guided tour can point at it and let taps through to it.
  final TourStop? anchor;

  const _CenterCircle({
    required this.label,
    required this.semantics,
    required this.fill,
    required this.foreground,
    required this.border,
    this.compactText = false,
    required this.onTap,
    this.anchor,
  });

  Widget _anchored(Widget circle) {
    final stop = anchor;
    return stop == null ? circle : TourAnchor(stop: stop, child: circle);
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: semantics,
      excludeSemantics: true,
      child: Transform.translate(
        offset: const Offset(0, -8),
        child: _anchored(Container(
          width: 60,
          height: 60,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: fill,
            border: Border.all(color: border, width: 2.5),
            boxShadow: const [
              BoxShadow(color: AppTokens.shadow, offset: Offset(0, 4), blurRadius: 10),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            shape: const CircleBorder(),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: onTap,
              child: Center(
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: foreground,
                    fontSize: compactText ? 11 : 15,
                    height: compactText ? 1.05 : 1.0,
                    fontWeight: FontWeight.w800,
                    letterSpacing: compactText ? 0 : 0.6,
                  ),
                ),
              ),
            ),
          ),
        )),
      ),
    );
  }
}
