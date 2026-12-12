import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/config/app_config.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/lifecycle/app_on_screen.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/map_credit.dart';
import '../../core/widgets/route_artwork.dart';
import '../../core/widgets/ui_kit.dart';
import '../../services/location/position_within.dart';
import '../trip/trip_actions.dart';
import '../trip/trip_status_card.dart';

/// Map first, like a maps app: the map fills the screen with a search bar on top, and a
/// sheet that pulls up from the bottom holds the trip, quick actions and the circles.
/// Tablets and desktops show the same content in a panel beside the map.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const _fallbackCentre = LatLng(12.9716, 77.5946);

  Timer? _refresh;
  final _map = MapController();
  bool _mapReady = false;
  LatLng? _me;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    // Skipped while the app is in the background, where nobody can see the cards.
    _refresh = Timer.periodic(const Duration(seconds: 15), (_) {
      if (appOnScreen()) ref.invalidate(familyStatusProvider);
    });
    // Without asking: Home only shows the person's spot if location is already allowed.
    WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
  }

  @override
  void dispose() {
    _refresh?.cancel();
    super.dispose();
  }

  /// Centres the map on the person. [ask] comes from the "My location" button, which may
  /// show the system prompt; the automatic try on open never does.
  Future<void> _locate({bool ask = false}) async {
    if (_locating) return;
    final live = ref.read(locationBatchServiceProvider).state.position;
    if (live != null && DateTime.now().difference(live.timestamp).inMinutes < 2) {
      _showMe(LatLng(live.latitude, live.longitude));
      return;
    }
    setState(() => _locating = true);
    try {
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied && ask) {
        permission = await Geolocator.requestPermission();
      }
      if (permission != LocationPermission.whileInUse && permission != LocationPermission.always) {
        if (ask) _note('Location is off. Allow it in your settings to see where you are.');
        return;
      }
      final pos = await positionWithin(const Duration(seconds: 8));
      _showMe(LatLng(pos.latitude, pos.longitude));
    } catch (e) {
      debugPrint('Home could not find the location: $e');
      if (ask) _note('Could not find your location. Try again outside or near a window.');
    } finally {
      if (mounted) setState(() => _locating = false);
    }
  }

  void _showMe(LatLng at) {
    if (!mounted) return;
    setState(() => _me = at);
    if (_mapReady) _map.move(at, 15);
  }

  void _note(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final activeTrip = ref.watch(activeTripProvider);
    final user = ref.watch(authProvider).user;
    final firstName = ((user?['name'] as String?) ?? '').split(' ').first;
    final unread = ref.watch(notificationsProvider).unread;
    final phone = context.screenSize == ScreenSize.mobile;
    final t = Theme.of(context).textTheme;

    final map = FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _me ?? _fallbackCentre,
        initialZoom: 15,
        onMapReady: () {
          _mapReady = true;
          if (_me != null) _map.move(_me!, 15);
        },
      ),
      children: [
        TileLayer(urlTemplate: AppConfig.osmTileUrl, userAgentPackageName: 'com.safecircle.app'),
        if (_me != null)
          MarkerLayer(
            markers: [
              Marker(point: _me!, width: 28, height: 28, child: const _YouAreHere()),
            ],
          ),
      ],
    );

    final searchBar = _SearchBar(
      label: activeTrip != null ? 'Trip in progress. Open it' : 'Where are you going?',
      onTap: () => context.go(activeTrip != null ? '/live-trip' : '/start-trip'),
      unread: unread,
    );

    final panel = <Widget>[
      Text(firstName.isEmpty ? 'Hello' : 'Hi $firstName', style: t.bodyMedium),
      const SizedBox(height: 2),
      Text(
        activeTrip != null ? 'Your trip is live' : 'Where to today?',
        style: t.headlineMedium,
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: _QuickAction(
              label: s.fakeCall,
              icon: LucideIcons.phoneCall,
              color: AppTokens.accentSoft,
              onTap: () => context.push('/fake-call'),
            ),
          ),
          Expanded(
            child: _QuickAction(
              label: 'Safe places',
              icon: LucideIcons.shieldCheck,
              color: AppTokens.mint,
              onTap: () => context.go('/places'),
            ),
          ),
          Expanded(
            child: _QuickAction(
              label: 'Following',
              icon: LucideIcons.route,
              color: AppTokens.mistSoft,
              onTap: () => context.go('/following'),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (activeTrip != null)
        TripStatusCard(
          trip: activeTrip,
          arrivedLabel: s.markArrivedSafe,
          onArrived: () => markTripArrived(context, ref),
          onOpen: () => context.go('/live-trip'),
        )
      else
        _StartTripCard(onStart: () => context.go('/start-trip')),
      const SizedBox(height: 8),
      _FamilySection(
        people: ref.watch(familyStatusProvider),
        onRetry: () => ref.invalidate(familyStatusProvider),
      ),
    ];

    final locateButton = _MapButton(
      label: _locating ? 'Finding you' : 'My location',
      icon: LucideIcons.locateFixed,
      onTap: _locating ? null : () => _locate(ask: true),
    );

    if (phone) {
      return Stack(
        children: [
          Positioned.fill(child: Semantics(label: 'Map of where you are', child: map)),
          Positioned(
            left: 12,
            right: 12,
            top: 12,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                searchBar,
                const SizedBox(height: 10),
                locateButton,
                const SizedBox(height: 6),
                const MapCredit(),
              ],
            ),
          ),
          DraggableScrollableSheet(
            initialChildSize: 0.5,
            minChildSize: 0.2,
            maxChildSize: 0.92,
            snap: true,
            snapSizes: const [0.5],
            builder: (context, controller) => _Sheet(controller: controller, children: panel),
          ),
        ],
      );
    }

    return Row(
      children: [
        Expanded(
          child: Stack(
            children: [
              Positioned.fill(child: Semantics(label: 'Map of where you are', child: map)),
              Positioned(
                left: 16,
                right: 16,
                top: 16,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 560), child: searchBar),
                    const SizedBox(height: 10),
                    locateButton,
                  ],
                ),
              ),
              const Positioned(right: 0, bottom: 0, child: MapCredit()),
            ],
          ),
        ),
        Container(
          width: context.screenSize == ScreenSize.desktop ? 440 : 380,
          decoration: const BoxDecoration(
            color: AppTokens.surface,
            boxShadow: [BoxShadow(color: AppTokens.shadow, offset: Offset(-4, 0), blurRadius: 20)],
          ),
          child: ListView(padding: const EdgeInsets.fromLTRB(24, 24, 24, 140), children: panel),
        ),
      ],
    );
  }
}

/// The pull-up sheet on phones, with a handle that says what it does.
class _Sheet extends StatelessWidget {
  final ScrollController controller;
  final List<Widget> children;

  const _Sheet({required this.controller, required this.children});

  @override
  Widget build(BuildContext context) {
    return ScrollConfiguration(
      behavior: ScrollConfiguration.of(context).copyWith(dragDevices: PointerDeviceKind.values.toSet()),
      child: DecoratedBox(
        decoration: const BoxDecoration(
          color: AppTokens.surface,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          boxShadow: [BoxShadow(color: AppTokens.shadow, offset: Offset(0, -6), blurRadius: 24)],
        ),
        // A mouse can drag the sheet too, so it works the same in a desktop browser.
        child: ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(20, 10, 20, 24),
          children: [
            Center(
              child: Semantics(
                label: 'Drag up for more',
                child: Container(
                  width: 44,
                  height: 5,
                  margin: const EdgeInsets.only(bottom: 14),
                  decoration: BoxDecoration(color: AppTokens.mist, borderRadius: BorderRadius.circular(99)),
                ),
              ),
            ),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _SearchBar extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final int unread;

  const _SearchBar({required this.label, required this.onTap, required this.unread});

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: Semantics(
            button: true,
            label: label,
            excludeSemantics: true,
            child: Material(
              color: AppTokens.surface,
              elevation: 3,
              shadowColor: AppTokens.shadow,
              shape: const StadiumBorder(),
              child: InkWell(
                customBorder: const StadiumBorder(),
                onTap: onTap,
                child: SizedBox(
                  height: 54,
                  child: Row(
                    children: [
                      const SizedBox(width: 18),
                      const Icon(LucideIcons.search, color: AppTokens.navy, size: 22),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: AppTokens.inkMuted),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        _AlertsButton(unread: unread),
      ],
    );
  }
}

/// A small labelled button floating on the map.
class _MapButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback? onTap;

  const _MapButton({required this.label, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppTokens.surface,
      elevation: 3,
      shadowColor: AppTokens.shadow,
      shape: const StadiumBorder(),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 18, color: AppTokens.navy),
              const SizedBox(width: 8),
              Text(label, style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.ink)),
            ],
          ),
        ),
      ),
    );
  }
}

class _YouAreHere extends StatelessWidget {
  const _YouAreHere();

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'You are here',
      child: Container(
        decoration: BoxDecoration(
          color: AppTokens.sky,
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
          boxShadow: const [BoxShadow(color: AppTokens.shadow, blurRadius: 8, offset: Offset(0, 2))],
        ),
      ),
    );
  }
}

/// The main action when no trip runs: the palette artwork with a short line and Start trip.
class _StartTripCard extends StatelessWidget {
  final VoidCallback onStart;

  const _StartTripCard({required this.onStart});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(24),
      child: Container(
        color: AppTokens.mint,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 120, child: RouteArtwork()),
            Container(
              color: AppTokens.navy,
              padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Walk home with your circle',
                    style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                  ),
                  const SizedBox(height: 4),
                  const Text(
                    'Pick a destination and the people who should follow along.',
                    style: TextStyle(color: AppTokens.onNavyMuted, fontSize: 15, height: 1.4),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton.icon(
                    onPressed: onStart,
                    icon: const Icon(LucideIcons.navigation, size: 20),
                    label: const Text('Start trip'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _QuickAction extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _QuickAction({required this.label, required this.icon, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
          child: Column(
            children: [
              Container(
                width: 60,
                height: 60,
                decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
                child: Icon(icon, color: AppTokens.navy, size: 26),
              ),
              const SizedBox(height: 8),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppTokens.ink),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AlertsButton extends StatelessWidget {
  final int unread;

  const _AlertsButton({required this.unread});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: unread > 0 ? '$unread new notifications' : 'Notifications',
      child: Material(
        color: unread > 0 ? AppTokens.accent : AppTokens.surface,
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: () => context.push('/notifications'),
          child: Container(
            constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(LucideIcons.bell, color: AppTokens.navy, size: 20),
                const SizedBox(width: 6),
                Text(
                  unread > 0 ? '$unread new' : 'Alerts',
                  style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Live status of everyone who shares their trips with this user.
class _FamilySection extends StatelessWidget {
  final AsyncValue<List<Map<String, dynamic>>> people;
  final VoidCallback onRetry;

  const _FamilySection({required this.people, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final list = people.valueOrNull ?? const [];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            const Expanded(child: SectionTitle('Your circles')),
            TextButton(
              onPressed: () => context.go('/circle'),
              child: const Text(
                'Manage',
                style: TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w800, fontSize: 16),
              ),
            ),
          ],
        ),
        if (people.hasError && list.isEmpty)
          Material(
            color: AppTokens.surface,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Could not load your circles\' trips. Check your connection and try again.',
                    style: t.bodyMedium,
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(LucideIcons.rotateCcw),
                    label: const Text('Try again'),
                  ),
                ],
              ),
            ),
          )
        else if (list.isEmpty)
          Material(
            color: AppTokens.surface,
            borderRadius: BorderRadius.circular(20),
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: () => context.go('/circle'),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  people.isLoading
                      ? 'Loading your circles...'
                      : 'Nobody shares trips with you yet. Make a circle or join one with a code.',
                  style: t.bodyMedium,
                ),
              ),
            ),
          )
        else
          for (final p in list) ...[
            _PersonCard(person: p),
            const SizedBox(height: 10),
          ],
      ],
    );
  }
}

class _PersonCard extends StatelessWidget {
  final Map<String, dynamic> person;

  const _PersonCard({required this.person});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final trip = person['trip'] as Map<String, dynamic>?;
    final status = trip?['status'] as String?;
    final sos = status == 'sos';
    final needsHelp = sos || status == 'alert';
    final open = trip?['open'] == true;
    final name = person['name'] as String? ?? '';
    final initials = name.split(' ').where((w) => w.isNotEmpty).take(2).map((w) => w[0]).join();
    final last = trip?['lastLocation'] as Map?;

    final Color bg = sos
        ? AppTokens.sosRed
        : needsHelp
            ? AppTokens.navy
            : open
                ? AppTokens.mint
                : AppTokens.surface;
    final Color fg = needsHelp ? Colors.white : AppTokens.ink;

    return Semantics(
      button: true,
      label: '$name. ${personStatusText(person)}',
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(20),
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: () => context.push('/family/person/${person['userId']}'),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTokens.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: open ? AppTokens.accent : AppTokens.line, width: 3),
                  ),
                  child: Text(initials, style: const TextStyle(fontWeight: FontWeight.w800, color: AppTokens.navy)),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: t.titleMedium?.copyWith(color: fg)),
                      Text(
                        personStatusText(person),
                        style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w700),
                      ),
                      if (open && last != null)
                        Text(
                          'Updated ${agoText(last['ts'] as String?)}',
                          style: TextStyle(color: needsHelp ? Colors.white70 : AppTokens.inkMuted, fontSize: 13),
                        ),
                    ],
                  ),
                ),
                Icon(LucideIcons.chevronRight, color: needsHelp ? Colors.white : AppTokens.navy),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
