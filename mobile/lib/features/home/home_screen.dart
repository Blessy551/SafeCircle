import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/config/app_config.dart';
import '../../core/lifecycle/app_on_screen.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/map_credit.dart';
import '../../core/widgets/page_header.dart';
import '../../services/location/position_within.dart';
import '../trip/trip_actions.dart';
import '../trip/trip_status_card.dart';

/// A scrolling page: greeting, your trip or a start card, quick tiles, destination search,
/// circle status, a live map of you and anyone on a trip, and the people in your circles.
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
    final people = ref.watch(familyStatusProvider);
    final list = people.valueOrNull ?? const <Map<String, dynamic>>[];
    final onTrip = [for (final p in list) if ((p['trip'] as Map?)?['open'] == true) p];

    // Every slot keeps its place whether or not a trip is running, so the map below is
    // never rebuilt from scratch when the trip card comes or goes.
    final children = <Widget>[
      _Greeting(firstName: firstName),
      const SizedBox(height: 14),
      activeTrip == null
          ? _WalkHomeCard(onStart: () => context.go('/start-trip'))
          : TripStatusCard(
              trip: activeTrip,
              arrivedLabel: s.markArrivedSafe,
              onArrived: () => markTripArrived(context, ref),
              onOpen: () => context.go('/live-trip'),
            ),
      const SizedBox(height: 12),
      _QuickActions(fakeCallLabel: s.fakeCall),
      const SizedBox(height: 12),
      _SearchBar(onTap: () => context.go(activeTrip == null ? '/start-trip' : '/live-trip')),
      const SizedBox(height: 12),
      _CircleStatusCard(people: people, onRetry: () => ref.invalidate(familyStatusProvider)),
      const SizedBox(height: 12),
      _LiveMapCard(
        map: _buildMap(onTrip),
        locating: _locating,
        onCenter: () => _locate(ask: true),
      ),
      const SizedBox(height: 12),
      _MyCircleCard(people: people, onRetry: () => ref.invalidate(familyStatusProvider)),
    ];

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: children),
      ),
    );
  }

  Widget _buildMap(List<Map<String, dynamic>> onTrip) {
    final markers = <Marker>[
      for (final p in onTrip)
        if ((p['trip'] as Map)['lastLocation'] case {'lat': final num lat, 'lng': final num lng})
          Marker(
            point: LatLng(lat.toDouble(), lng.toDouble()),
            width: 90,
            height: 74,
            alignment: Alignment.topCenter,
            child: _PersonPin(
              name: p['name'] as String? ?? '',
              onTap: () => context.push('/family/person/${p['userId']}'),
            ),
          ),
      if (_me != null) Marker(point: _me!, width: 28, height: 28, child: const _YouAreHere()),
    ];
    final firstOther = markers.isEmpty ? null : markers.first.point;
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _me ?? firstOther ?? _fallbackCentre,
        initialZoom: 14,
        // The mouse wheel scrolls the page rather than zooming the small map.
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.scrollWheelZoom),
        onMapReady: () {
          _mapReady = true;
          if (_me != null) _map.move(_me!, 15);
        },
      ),
      children: [
        TileLayer(urlTemplate: AppConfig.osmTileUrl, userAgentPackageName: 'com.safecircle.app'),
        MarkerLayer(markers: markers),
        const MapCredit(),
      ],
    );
  }
}

class _Greeting extends StatelessWidget {
  final String firstName;

  const _Greeting({required this.firstName});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Eyebrow(firstName.isEmpty ? 'Namaste' : 'Namaste, $firstName'),
          const SizedBox(height: 4),
          Semantics(
            header: true,
            child: Text(
              'Where to today?',
              style: AppFonts.display(const TextStyle(fontSize: 32, height: 1.1, fontWeight: FontWeight.w600, color: AppTokens.ink)),
            ),
          ),
        ],
      ),
    );
  }
}

/// "Search for a destination": opens trip planning, where the real search is.
class _SearchBar extends StatelessWidget {
  final VoidCallback onTap;

  const _SearchBar({required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Search for a destination',
      excludeSemantics: true,
      child: Material(
        color: AppTokens.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
          side: const BorderSide(color: AppTokens.line),
        ),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
          onTap: onTap,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                Icon(LucideIcons.search, size: 18, color: AppTokens.inkMuted),
                SizedBox(width: 10),
                Flexible(
                  child: Text(
                    'Search for a destination',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14, color: AppTokens.inkMuted),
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

/// Navy card that sums up the circle in one line, with a row of faces.
class _CircleStatusCard extends StatelessWidget {
  final AsyncValue<List<Map<String, dynamic>>> people;
  final VoidCallback onRetry;

  const _CircleStatusCard({required this.people, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final list = people.valueOrNull ?? const <Map<String, dynamic>>[];
    String status(Map<String, dynamic> p) => ((p['trip'] as Map?)?['status'] as String?) ?? '';
    bool open(Map<String, dynamic> p) => (p['trip'] as Map?)?['open'] == true;
    String first(Map<String, dynamic> p) => ((p['name'] as String?) ?? '').split(' ').first;

    final help = list.where((p) => status(p) == 'sos' || status(p) == 'alert').toList();
    final travelling = list.where(open).toList();

    late final String title;
    late final String body;
    VoidCallback? onTap;
    var urgent = false;
    if (people.hasError && list.isEmpty) {
      title = 'Could not reach your circle';
      body = 'Check your connection and try again.';
      onTap = onRetry;
    } else if (people.isLoading && list.isEmpty) {
      title = 'Checking on your circle';
      body = 'One moment.';
    } else if (list.isEmpty) {
      title = 'Build your circle';
      body = 'Add the people who should know you got home safe.';
      onTap = () => context.go('/circle');
    } else if (help.isNotEmpty) {
      urgent = true;
      final p = help.first;
      title = status(p) == 'sos' ? '${first(p)} sent an SOS' : '${first(p)} may need help';
      body = 'Tap to see where they are now.';
      onTap = () => context.push('/family/person/${p['userId']}');
    } else if (travelling.isNotEmpty) {
      title = travelling.length == 1 ? '${first(travelling.first)} is on a trip' : '${travelling.length} people on a trip';
      body = 'Their trips are on the map below. Tap to follow.';
      onTap = () => context.go('/following');
    } else {
      title = 'No trips right now';
      body = '${list.length} ${list.length == 1 ? 'person' : 'people'} in your circles. Their trips show up here.';
      onTap = () => context.go('/circle');
    }

    final faces = (help.isNotEmpty ? help : (travelling.isNotEmpty ? travelling : list)).toList();
    return Semantics(
      button: onTap != null,
      label: 'Circle status. $title. $body',
      excludeSemantics: true,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTokens.cardRadius),
          onTap: onTap,
          child: Ink(
            decoration: urgent
                ? BoxDecoration(color: AppTokens.sosRed, borderRadius: BorderRadius.circular(AppTokens.cardRadius))
                : AppTheme.heroDecoration(HeroTone.green),
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Eyebrow('Circle status', color: AppTokens.onNavyMuted),
                const SizedBox(height: 6),
                Text(
                  title,
                  style: AppFonts.display(const TextStyle(fontSize: 22, height: 1.15, fontWeight: FontWeight.w600, color: Colors.white)),
                ),
                const SizedBox(height: 6),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Text(body, style: const TextStyle(fontSize: 13.5, height: 1.4, color: AppTokens.onNavyMuted)),
                    ),
                    if (faces.isNotEmpty) ...[
                      const SizedBox(width: 12),
                      _FaceStack(names: [for (final p in faces) (p['name'] as String?) ?? '']),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Up to three overlapping faces and a "+n" for the rest.
class _FaceStack extends StatelessWidget {
  final List<String> names;

  const _FaceStack({required this.names});

  @override
  Widget build(BuildContext context) {
    const size = 40.0;
    const step = 28.0;
    final shown = names.take(3).toList();
    final extra = names.length - shown.length;
    final count = shown.length + (extra > 0 ? 1 : 0);
    return SizedBox(
      width: size + step * (count - 1),
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(left: step * i, child: InitialsAvatar(name: shown[i], size: size, ring: Colors.white)),
          if (extra > 0)
            Positioned(
              left: step * shown.length,
              child: Container(
                width: size,
                height: size,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppTokens.navy,
                  borderRadius: BorderRadius.circular(size * 0.28),
                  border: Border.all(color: Colors.white, width: 2),
                ),
                child: Text('+$extra', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
              ),
            ),
        ],
      ),
    );
  }
}

/// White card with a title row and the real map below it.
class _LiveMapCard extends StatelessWidget {
  final Widget map;
  final bool locating;
  final VoidCallback onCenter;

  const _LiveMapCard({required this.map, required this.locating, required this.onCenter});

  @override
  Widget build(BuildContext context) {
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 12),
            child: Row(
              children: [
                const Expanded(child: _CardTitle(eyebrow: 'Live map', title: 'Where your circle is')),
                TextButton.icon(
                  onPressed: locating ? null : onCenter,
                  style: TextButton.styleFrom(
                    backgroundColor: AppTokens.mint,
                    foregroundColor: AppTokens.navy,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                  ),
                  icon: const Icon(LucideIcons.mapPin, size: 18),
                  label: Text(locating ? 'Finding you' : 'Center map'),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 280,
            child: Semantics(label: 'Map of you and anyone on a trip in your circles', child: map),
          ),
        ],
      ),
    );
  }
}

class _CardTitle extends StatelessWidget {
  final String eyebrow;
  final String title;

  const _CardTitle({required this.eyebrow, required this.title});

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Eyebrow(eyebrow),
        const SizedBox(height: 4),
        Text(
          title,
          style: AppFonts.heading(const TextStyle(fontSize: 17, height: 1.2, fontWeight: FontWeight.w700, color: AppTokens.ink)),
        ),
      ],
    );
  }
}

/// A person on a trip: a coloured teardrop pin with their initial and a name tag.
class _PersonPin extends StatelessWidget {
  final String name;
  final VoidCallback onTap;

  const _PersonPin({required this.name, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colour = InitialsAvatar.colourFor(name);
    final fg = colour == AppTokens.accent || colour == AppTokens.mintDeep ? AppTokens.navy : Colors.white;
    return Semantics(
      button: true,
      label: '$name on a trip. Open',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Transform.rotate(
              angle: 0.785398, // 45 degrees, so the sharp corner points down.
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colour,
                  border: Border.all(color: Colors.white, width: 3),
                  borderRadius: const BorderRadius.only(
                    topLeft: Radius.circular(18),
                    topRight: Radius.circular(18),
                    bottomLeft: Radius.circular(18),
                    bottomRight: Radius.circular(4),
                  ),
                  boxShadow: const [BoxShadow(color: AppTokens.shadow, blurRadius: 8, offset: Offset(0, 3))],
                ),
                child: Transform.rotate(
                  angle: -0.785398,
                  child: Text(
                    InitialsAvatar.initialsOf(name).characters.take(1).toString(),
                    style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(8)),
              child: Text(
                name.split(' ').first,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: AppTokens.ink),
              ),
            ),
          ],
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

/// Three tiles: Fake call (blue), Safe places (amber), Following (green).
class _QuickActions extends StatelessWidget {
  final String fakeCallLabel;

  const _QuickActions({required this.fakeCallLabel});

  @override
  Widget build(BuildContext context) {
    return IntrinsicHeight(
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _Tile(
              title: fakeCallLabel,
              subtitle: 'Leave a moment',
              icon: LucideIcons.phoneCall,
              colour: AppTokens.sky,
              onTap: () => context.push('/fake-call'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _Tile(
              title: 'Safe places',
              subtitle: 'Police, hospitals',
              icon: LucideIcons.shieldCheck,
              colour: AppTokens.accent,
              onTap: () => context.go('/places'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: _Tile(
              title: 'Following',
              subtitle: 'Who is on a trip',
              icon: LucideIcons.usersRound,
              colour: AppTokens.lilac,
              onTap: () => context.go('/following'),
            ),
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color colour;
  final VoidCallback onTap;

  const _Tile({required this.title, required this.subtitle, required this.icon, required this.colour, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final light = colour == AppTokens.accent;
    final fg = light ? AppTokens.ink : Colors.white;
    return Semantics(
      button: true,
      label: '$title. $subtitle',
      excludeSemantics: true,
      child: Material(
        color: colour,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: fg, size: 20),
                const SizedBox(height: 14),
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: fg)),
                Text(
                  subtitle,
                  maxLines: 2,
                  style: TextStyle(fontSize: 11.5, color: light ? AppTokens.inkMuted : Colors.white.withValues(alpha: 0.8)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Deep teal card that starts a trip, with the kolam in the corner.
class _WalkHomeCard extends StatelessWidget {
  final VoidCallback onStart;

  const _WalkHomeCard({required this.onStart});

  @override
  Widget build(BuildContext context) {
    return HeroCard(
      eyebrow: 'Your next trip',
      title: 'Walk home with your circle',
      titleSize: 24,
      body: 'Pick a destination and who follows. They see you until you arrive.',
      child: ElevatedButton(
        onPressed: onStart,
        style: ElevatedButton.styleFrom(
          backgroundColor: AppTokens.accent,
          foregroundColor: AppTokens.ink,
          minimumSize: const Size(140, 46),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(child: Text('Start trip', overflow: TextOverflow.ellipsis)),
            SizedBox(width: 8),
            Icon(LucideIcons.arrowRight, size: 18),
          ],
        ),
      ),
    );
  }
}

/// The people in your circles, with what each is doing now.
class _MyCircleCard extends StatelessWidget {
  final AsyncValue<List<Map<String, dynamic>>> people;
  final VoidCallback onRetry;

  const _MyCircleCard({required this.people, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final list = people.valueOrNull ?? const <Map<String, dynamic>>[];
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 6),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Expanded(
                child: Padding(
                  padding: EdgeInsets.only(left: 4),
                  child: _CardTitle(eyebrow: 'Your people', title: 'Your circles'),
                ),
              ),
              TextButton(
                onPressed: () => context.go('/circle'),
                style: TextButton.styleFrom(foregroundColor: AppTokens.navy),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: Text('View all', overflow: TextOverflow.ellipsis)),
                    SizedBox(width: 6),
                    Icon(LucideIcons.arrowRight, size: 18),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          if (people.hasError && list.isEmpty) ...[
            Text('Could not load your circles\' trips. Check your connection and try again.', style: t.bodyMedium),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: onRetry,
                icon: const Icon(LucideIcons.rotateCcw),
                label: const Text('Try again'),
              ),
            ),
          ] else if (list.isEmpty)
            Text(
              people.isLoading
                  ? 'Loading your circles...'
                  : 'Nobody shares trips with you yet. Make a circle or join one with a code.',
              style: t.bodyMedium,
            )
          else
            for (final p in list) ...[
              _PersonRow(person: p),
              const SizedBox(height: 10),
            ],
        ],
      ),
    );
  }
}

class _PersonRow extends StatelessWidget {
  final Map<String, dynamic> person;

  const _PersonRow({required this.person});

  @override
  Widget build(BuildContext context) {
    final trip = person['trip'] as Map<String, dynamic>?;
    final status = trip?['status'] as String?;
    final sos = status == 'sos';
    final needsHelp = sos || status == 'alert';
    final open = trip?['open'] == true;
    final name = person['name'] as String? ?? '';
    final last = trip?['lastLocation'] as Map?;

    final Color bg = sos
        ? AppTokens.sosRed
        : needsHelp
            ? AppTokens.navy
            : AppTokens.background;
    final Color fg = needsHelp ? Colors.white : AppTokens.ink;
    final Color sub = needsHelp ? Colors.white : AppTokens.inkMuted;
    final Color dot = needsHelp ? Colors.white : (open ? AppTokens.sky : AppTokens.safeGreen);

    return Semantics(
      button: true,
      label: '$name. ${personStatusText(person)}',
      excludeSemantics: true,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(12),
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () => context.push('/family/person/${person['userId']}'),
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Row(
              children: [
                InitialsAvatar(name: name, size: 40),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(name, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: fg)),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Container(width: 7, height: 7, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              personStatusText(person),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 13, color: sub, fontWeight: FontWeight.w500),
                            ),
                          ),
                        ],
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
