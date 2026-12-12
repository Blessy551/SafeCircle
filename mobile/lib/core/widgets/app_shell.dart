import 'package:flutter/material.dart';
import '../navigation/go_home.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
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

String _titleFor(String location) => switch (_destFor(location)) {
      _Dest.trip => location.startsWith('/live-trip') ? 'Live trip' : 'Trips',
      _Dest.following => 'Following',
      _Dest.circle => 'Circle',
      _Dest.places => 'Places',
      _Dest.settings => 'Settings',
      _ => 'SafeCircle',
    };

/// Phones: a page header, a floating navy bar (Home, Trips, Circle, Places, Settings)
/// and a round SOS button above it on every page. Following is one tap from Home.
/// Tablet and desktop: one top bar with every section as a labeled tab.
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
      // Home draws its own greeting header; every other page gets the shared one.
      final showHeader = current != _Dest.home;
      return backHome(Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              if (showHeader) PageHeader(eyebrow: 'SafeCircle', title: _titleFor(location)),
              Expanded(child: child),
            ],
          ),
        ),
        // SOS stays one tap away on every main page, floating just above the bar.
        floatingActionButton: _SosFab(onTap: sos, pulse: tripActive),
        floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
        bottomNavigationBar: _BottomBar(
          items: [tabs[0], tabs[1], tabs[3], tabs[4], tabs[5]],
          current: current,
          onSelect: go,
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
      floatingActionButton: showSos ? SosButton(onPressed: sos) : null,
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
    ));
  }
}

class _BrandIcon extends StatelessWidget {
  const _BrandIcon();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 34,
      height: 34,
      decoration: const BoxDecoration(color: AppTokens.navy, shape: BoxShape.circle),
      child: const Icon(LucideIcons.shieldCheck, color: Colors.white, size: 18),
    );
  }
}

/// Floating navy bar. The current tab sits on a yellow tile.
class _BottomBar extends StatelessWidget {
  final List<(_Dest, String, IconData)> items;
  final _Dest? current;
  final void Function(_Dest) onSelect;

  const _BottomBar({required this.items, required this.current, required this.onSelect});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 10),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
        child: Container(
          height: 68,
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: AppTokens.navy,
            borderRadius: BorderRadius.circular(26),
            boxShadow: const [BoxShadow(color: Color(0x4D193540), offset: Offset(0, 12), blurRadius: 30)],
          ),
          child: Row(
            children: [
              for (final (dest, label, icon) in items)
                Expanded(
                  child: _BottomItem(
                    label: label,
                    icon: icon,
                    selected: current == dest,
                    onTap: () => onSelect(dest),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BottomItem extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _BottomItem({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final fg = selected ? AppTokens.navy : AppTokens.onNavyFaint;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              color: selected ? AppTokens.accent : Colors.transparent,
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, size: 21, color: fg),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: fg),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Round coral SOS button above the bar, pulsing during a trip.
class _SosFab extends StatefulWidget {
  final VoidCallback onTap;
  final bool pulse;

  const _SosFab({required this.onTap, required this.pulse});

  @override
  State<_SosFab> createState() => _SosFabState();
}

class _SosFabState extends State<_SosFab> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  void _sync() {
    final animate = widget.pulse && !MediaQuery.disableAnimationsOf(context);
    if (animate && !_c.isAnimating) {
      _c.repeat();
    } else if (!animate && _c.isAnimating) {
      _c.stop();
      _c.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_SosFab oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const size = 64.0;
    return Semantics(
      button: true,
      label: 'Send SOS alert to your circle',
      excludeSemantics: true,
      child: Stack(
        alignment: Alignment.center,
        clipBehavior: Clip.none,
        children: [
          AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final t = Curves.easeOut.transform(_c.value);
              return IgnorePointer(
                child: Transform.scale(
                  scale: 1 + 0.35 * t,
                  child: Container(
                    width: size,
                    height: size,
                    decoration: BoxDecoration(
                      color: AppTokens.sosCoral.withValues(alpha: widget.pulse ? 0.4 * (1 - t) : 0),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
              );
            },
          ),
          Material(
            color: AppTokens.sosRed,
            shape: const CircleBorder(side: BorderSide(color: Colors.white, width: 3)),
            elevation: 6,
            shadowColor: const Color(0x66C8473A),
            child: InkWell(
              customBorder: const CircleBorder(),
              onTap: widget.onTap,
              child: const SizedBox(
                width: size,
                height: size,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(LucideIcons.siren, size: 20, color: Colors.white),
                    Text('SOS', style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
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

class _TopBar extends StatelessWidget {
  final List<(_Dest, String, IconData)> tabs;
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
          const _BrandIcon(),
          if (showBrandName) ...[
            const SizedBox(width: 10),
            Text(
              'SafeCircle',
              style: AppFonts.heading(const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppTokens.ink)),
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
                      Padding(
                        padding: const EdgeInsets.only(left: 4),
                        child: Semantics(
                          selected: current == dest,
                          child: TextButton.icon(
                            onPressed: () => onSelect(dest),
                            style: TextButton.styleFrom(
                              foregroundColor: current == dest ? AppTokens.navy : AppTokens.inkMuted,
                              backgroundColor: current == dest ? AppTokens.accent : null,
                              minimumSize: const Size(48, 48),
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                            ),
                            icon: Icon(icon, size: 20),
                            label: Text(label),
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
