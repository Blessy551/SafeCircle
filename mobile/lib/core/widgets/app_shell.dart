import 'package:flutter/material.dart';
import '../navigation/go_home.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../features/onboarding/tour_anchor.dart';
import '../layout/breakpoints.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
import 'page_header.dart';
import 'sos_button.dart';

/// Shell paths that put the bottom nav on screen on phones.
const shellPaths = {'/home', '/start-trip', '/live-trip', '/following', '/circle', '/places', '/settings'};

enum _Dest { home, trip, following, circle, places, settings }

_Dest? _destFor(String location) {
  if (location.startsWith('/home')) return _Dest.home;
  if (location.startsWith('/start-trip') || location.startsWith('/live-trip')) return _Dest.trip;
  if (location.startsWith('/following')) return _Dest.following;
  if (location.startsWith('/circle')) return _Dest.circle;
  if (location.startsWith('/places')) return _Dest.places;
  if (location.startsWith('/settings')) return _Dest.settings;
  return null;
}

/// Phones: a header with the logo, Settings and Alerts; the bottom bar comes from
/// TripRuntime. Tablet and desktop: one top bar with every section as a labeled tab.
class AppShell extends ConsumerWidget {
  final String location;
  final Widget child;

  const AppShell({super.key, required this.location, required this.child});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    final tripActive = ref.watch(activeTripProvider) != null;
    final mobile = context.isMobile;
    final current = _destFor(location);

    void go(_Dest d) => switch (d) {
          _Dest.home => context.go('/home'),
          _Dest.trip => context.go(tripActive ? '/live-trip' : '/start-trip'),
          _Dest.following => context.go('/following'),
          _Dest.circle => context.go('/circle'),
          _Dest.places => context.go('/places'),
          _Dest.settings => context.go('/settings'),
        };
    void sos() => context.push('/sos-countdown');

    final tabs = [
      (_Dest.home, s.navHome, LucideIcons.house),
      (_Dest.trip, 'Trips', LucideIcons.route),
      (_Dest.following, 'Following', LucideIcons.radar),
      (_Dest.circle, 'Circle', LucideIcons.usersRound),
      (_Dest.places, s.navPlaces, LucideIcons.mapPin),
      (_Dest.settings, s.navSettings, LucideIcons.settings),
    ];

    // Off Home, system and browser back go Home rather than popping out of the app.
    Widget backHome(Widget page) => current == _Dest.home ? page : BackGoesHome(child: page);

    if (mobile) {
      // The bottom bar with SOS is drawn by TripRuntime under every phone screen;
      // the shell adds the header: logo, Settings gear and Alerts.
      return backHome(Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _PhoneHeader(onSettings: () => go(_Dest.settings), settingsOpen: current == _Dest.settings),
              Expanded(child: child),
            ],
          ),
        ),
      ));
    }

    // On larger screens, Home and Start trip keep the large SOS button when no
    // trip is running; during a trip TripRuntime floats one over every screen.
    final showSos = !tripActive && (current == _Dest.home || location.startsWith('/start-trip'));
    return backHome(Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            _TopBar(tabs: tabs, current: current, onSelect: go, showBrandName: context.isDesktop),
            Expanded(child: child),
          ],
        ),
      ),
      floatingActionButton: showSos ? TourAnchor(stop: TourStop.sos, child: SosButton(onPressed: sos)) : null,
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    ));
  }
}

/// Phone header: "Safe Circle" with the kolam logo, then the Settings gear and Alerts.
class _PhoneHeader extends StatelessWidget {
  final VoidCallback onSettings;
  final bool settingsOpen;

  const _PhoneHeader({required this.onSettings, required this.settingsOpen});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 12, 6),
      child: Row(
        children: [
          const BrandMark(),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'Safe Circle',
              style: AppFonts.display(const TextStyle(fontSize: 19, fontWeight: FontWeight.w600, color: AppTokens.ink)),
            ),
          ),
          TourAnchor(
            stop: TourStop.settings,
            child: Semantics(
              selected: settingsOpen,
              child: IconButton(
                tooltip: 'Settings',
                onPressed: onSettings,
                style: IconButton.styleFrom(
                  backgroundColor: settingsOpen ? AppTokens.mintDeep : AppTokens.surface,
                  side: const BorderSide(color: AppTokens.line),
                ),
                icon: const Icon(LucideIcons.settings, size: 18, color: AppTokens.navy),
              ),
            ),
          ),
          const SizedBox(width: 6),
          const TourAnchor(stop: TourStop.alerts, child: NotificationBell()),
        ],
      ),
    );
  }
}

class _TopBar extends StatelessWidget {
  final List<(_Dest, String, IconData)> tabs;

  /// The guided tour points at these tabs on wide screens.
  static Widget _tourAnchor(_Dest dest, Widget tab) {
    final stop = switch (dest) {
      _Dest.home => TourStop.home,
      _Dest.trip => TourStop.trip,
      _Dest.circle => TourStop.circles,
      _Dest.places => TourStop.places,
      _Dest.settings => TourStop.settings,
      _Dest.following => null,
    };
    return stop == null ? tab : TourAnchor(stop: stop, child: tab);
  }

  final _Dest? current;
  final void Function(_Dest) onSelect;
  final bool showBrandName;

  const _TopBar({required this.tabs, required this.current, required this.onSelect, required this.showBrandName});

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 68,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: const BoxDecoration(
        color: AppTokens.surface,
        boxShadow: [BoxShadow(color: AppTokens.shadow, offset: Offset(0, 4), blurRadius: 16)],
      ),
      child: Row(
        children: [
          const BrandMark(size: 34),
          if (showBrandName) ...[
            const SizedBox(width: 10),
            Text(
              'Safe Circle',
              style: AppFonts.display(const TextStyle(fontSize: 21, fontWeight: FontWeight.w600, color: AppTokens.ink)),
            ),
          ],
          const SizedBox(width: 16),
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (dest, label, icon) in tabs)
                      _tourAnchor(
                        dest,
                        Padding(
                          padding: const EdgeInsets.only(left: 4),
                          child: Semantics(
                            selected: current == dest,
                            child: TextButton.icon(
                              onPressed: () => onSelect(dest),
                              style: TextButton.styleFrom(
                                foregroundColor: current == dest ? AppTokens.navy : AppTokens.inkMuted,
                                backgroundColor: current == dest ? AppTokens.mintDeep : null,
                                minimumSize: const Size(48, 48),
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
                              ),
                              icon: Icon(icon, size: 20),
                              label: Text(label),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
