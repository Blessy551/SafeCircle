import 'package:flutter/material.dart';
import '../navigation/go_home.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../layout/breakpoints.dart';
import '../providers/app_providers.dart';
import '../theme/app_theme.dart';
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
      _Dest.trip => location.startsWith('/live-trip') ? 'Live trip' : 'Start trip',
      _Dest.following => 'Following',
      _Dest.circle => 'My circle',
      _Dest.places => 'Safe places',
      _Dest.settings => 'Settings',
      _ => 'SafeCircle',
    };

/// Phones: compact header plus a bottom bar (Home, Trip, Places, SOS).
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
      (_Dest.home, s.navHome, LucideIcons.layoutGrid),
      (_Dest.trip, 'Trip', LucideIcons.navigation),
      (_Dest.following, 'Following', LucideIcons.route),
      (_Dest.circle, s.navCircle, LucideIcons.users),
      (_Dest.places, s.navPlaces, LucideIcons.mapPin),
      (_Dest.settings, s.navSettings, LucideIcons.settings),
    ];

    // Off Home, system and browser back go Home rather than popping out of the app.
    Widget backHome(Widget page) => current == _Dest.home ? page : BackGoesHome(child: page);

    if (mobile) {
      return backHome(Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _CompactHeader(
                title: _titleFor(location),
                circleSelected: current == _Dest.circle,
                settingsSelected: current == _Dest.settings,
                onCircle: () => go(_Dest.circle),
                onSettings: () => go(_Dest.settings),
              ),
              Expanded(child: child),
            ],
          ),
        ),
        bottomNavigationBar: _BottomBar(
          items: [tabs[0], tabs[1], tabs[2], tabs[4]],
          current: current,
          onSelect: go,
          onSos: sos,
          tripActive: tripActive,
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

class _CompactHeader extends StatelessWidget {
  final String title;
  final bool circleSelected;
  final bool settingsSelected;
  final VoidCallback onCircle;
  final VoidCallback onSettings;

  const _CompactHeader({
    required this.title,
    required this.circleSelected,
    required this.settingsSelected,
    required this.onCircle,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 56,
      padding: const EdgeInsets.only(left: 16, right: 8),
      decoration: const BoxDecoration(
        color: AppTokens.background,
        border: Border(bottom: BorderSide(color: AppTokens.line)),
      ),
      child: Row(
        children: [
          const _BrandIcon(),
          const SizedBox(width: 10),
          Expanded(
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).appBarTheme.titleTextStyle,
              ),
            ),
          ),
          _HeaderLink(label: 'Circle', icon: LucideIcons.users, selected: circleSelected, onTap: onCircle),
          _HeaderLink(label: 'Settings', icon: LucideIcons.settings, selected: settingsSelected, onTap: onSettings),
        ],
      ),
    );
  }
}

class _HeaderLink extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  const _HeaderLink({required this.label, required this.icon, required this.selected, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      selected: selected,
      child: TextButton.icon(
        onPressed: onTap,
        style: TextButton.styleFrom(
          foregroundColor: AppTokens.navy,
          backgroundColor: selected ? AppTokens.mint : null,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          minimumSize: const Size(48, 48),
          shape: const StadiumBorder(),
          textStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
        ),
        icon: Icon(icon, size: 18),
        label: Text(label),
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  final List<(_Dest, String, IconData)> items;
  final _Dest? current;
  final void Function(_Dest) onSelect;
  final VoidCallback onSos;
  final bool tripActive;

  const _BottomBar({
    required this.items,
    required this.current,
    required this.onSelect,
    required this.onSos,
    required this.tripActive,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppTokens.surface,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [BoxShadow(color: AppTokens.shadow, offset: Offset(0, -6), blurRadius: 24)],
      ),
      child: SafeArea(
        top: false,
        child: SizedBox(
          height: 72,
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
              Expanded(child: _SosItem(onTap: onSos, pulse: tripActive)),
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
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 56,
              height: 30,
              decoration: BoxDecoration(
                color: selected ? AppTokens.mint : Colors.transparent,
                borderRadius: BorderRadius.circular(99),
              ),
              child: Icon(icon, size: 22, color: selected ? AppTokens.navy : AppTokens.inkMuted),
            ),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? AppTokens.ink : AppTokens.inkMuted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The SOS slot of the bottom bar: red, labeled, and pulsing during a trip.
class _SosItem extends StatefulWidget {
  final VoidCallback onTap;
  final bool pulse;

  const _SosItem({required this.onTap, required this.pulse});

  @override
  State<_SosItem> createState() => _SosItemState();
}

class _SosItemState extends State<_SosItem> with SingleTickerProviderStateMixin {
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
  void didUpdateWidget(_SosItem oldWidget) {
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
    return Semantics(
      button: true,
      label: 'Send SOS alert to your circle',
      excludeSemantics: true,
      child: Center(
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
                    scale: 1 + 0.3 * t,
                    child: Container(
                      width: 72,
                      height: 56,
                      decoration: BoxDecoration(
                        color: AppTokens.sosRed.withValues(alpha: widget.pulse ? 0.25 * (1 - t) : 0),
                        borderRadius: BorderRadius.circular(99),
                      ),
                    ),
                  ),
                );
              },
            ),
            Material(
              color: AppTokens.sosRed,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: widget.onTap,
                child: const SizedBox(
                  width: 72,
                  height: 56,
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(LucideIcons.siren, size: 20, color: Colors.white),
                      Text('SOS', style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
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
            const Text(
              'SafeCircle',
              style: TextStyle(fontFamily: 'Nunito', fontSize: 20, fontWeight: FontWeight.w800, color: AppTokens.ink),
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
                              backgroundColor: current == dest ? AppTokens.mint : null,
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
