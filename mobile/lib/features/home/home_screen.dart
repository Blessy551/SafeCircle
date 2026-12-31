import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../core/widgets/route_map.dart';
import '../../core/lifecycle/app_on_screen.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/providers/recent_destinations.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/map_credit.dart';
import '../../core/widgets/page_header.dart';
import '../../services/location/position_within.dart';
import '../../services/permissions/trip_permissions.dart';
import '../fakecall/fake_call_scheduler.dart';
import '../onboarding/onboarding_state.dart';
import '../trip/start_trip_screen.dart';
import '../trip/trip_actions.dart';
import '../trip/trip_permission_flow.dart';
import '../trip/trip_status_card.dart';
import '../../core/widgets/nav_pill_room.dart';
import '../../services/trip_socket/trip_socket.dart';

/// A scrolling page: greeting, your trip or a start card, quick tiles, destination search,
/// circle status, a live map of you and anyone on a trip, and the people in your circles.
class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  /// Set once the first-run permission screens were shown on this device.
  static const _permissionsAskedKey = 'perm.askedAtSignIn';

  Timer? _refresh;
  final _map = MapController();
  bool _mapReady = false;
  bool _centredOnCircle = false;
  LatLng? _me;
  bool _locating = false;

  @override
  void initState() {
    super.initState();
    // Skipped while the app is in the background, where nobody can see the cards.
    _refresh = Timer.periodic(const Duration(seconds: 15), (_) {
      if (appOnScreen()) ref.invalidate(familyStatusProvider);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _askPermissionsOnce());
  }

  /// The first time someone signs in on this device (a new account or a fresh install), ask
  /// for location and notifications with our own explanations. After that, Home only shows
  /// the person's spot if location is already allowed.
  Future<void> _askPermissionsOnce() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_permissionsAskedKey) != true) {
      await prefs.setBool(_permissionsAskedKey, true);
      final gateway = ref.read(permissionGatewayProvider);
      if (gateway != null && mounted) {
        await runTripPermissionFlow(context, gateway);
      } else if (kIsWeb) {
        // The browser shows its own prompt.
        try {
          await Geolocator.requestPermission();
        } catch (e) {
          debugPrint('Browser location prompt failed: $e');
        }
      }
    }
    await _offerNotifications();
    // The guided tour follows the permission screens, once per device, never during a trip.
    if (mounted && ref.read(activeTripProvider) == null) {
      unawaited(ref.read(tourProvider.notifier).startIfNew());
    }
    if (mounted) await _locate();
  }

  Future<void> _offerNotifications() async {
    final gateway = ref.read(permissionGatewayProvider);
    if (gateway == null || !mounted) return;
    try {
      await offerNotificationsOnce(context, gateway, mayShow: _nothingUrgent);
    } catch (e) {
      debugPrint('Could not offer notifications: $e');
    }
  }

  /// Home itself is in front: no SOS, check-in, fake call or trip.
  bool _nothingUrgent() =>
      mounted &&
      GoRouter.of(context).routerDelegate.currentConfiguration.lastOrNull?.matchedLocation == '/home' &&
      ref.read(activeTripProvider) == null &&
      !ref.read(checkinDueProvider) &&
      !ref.read(sosInProgressProvider).value &&
      !ref.read(fakeCallProvider).ringPending;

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
        if (ask && permission == LocationPermission.deniedForever && !kIsWeb) {
          await Geolocator.openAppSettings();
        } else if (ask) {
          _note('Location is off. Allow it in your settings to see where you are.');
        }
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
      _Greeting(firstName: firstName, onTrip: activeTrip != null, emergency: activeTrip?['emergencySosId'] != null),
      const SizedBox(height: 14),
      activeTrip == null
          ? _WhereToCard(
              recent: ref.watch(recentDestinationsProvider).valueOrNull ?? const [],
              onPick: (place) => context.go('/start-trip', extra: place),
              onNoDestination: () => context.go('/start-trip', extra: StartTripScreen.withoutDestination),
            )
          : TripStatusCard(
              trip: activeTrip,
              status: shownTripStatus(ref.watch(tripSocketProvider), activeTrip),
              arrivedLabel: "I'm safe",
              onArrived: () => confirmSafeOnTrip(context, ref),
              onOpen: () => context.go('/live-trip'),
            ),
      // When all is calm the faces below say enough. Anything else gets the card, red for an SOS.
      if (_calm(people.hasError, list))
        const SizedBox(height: 12)
      else
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: _CircleStatusCard(people: people, onRetry: () => ref.invalidate(familyStatusProvider)),
        ),
      _ShortcutRow(people: list, fakeCallLabel: s.fakeCall),
      const SizedBox(height: 12),
      PillDock(
        builder: (context, height) => _LiveMapCard(
          map: _buildMap(onTrip),
          locating: _locating,
          onCenter: () => _locate(ask: true),
          height: height,
        ),
      ),
      const SizedBox(height: 12),
      _MyCircleCard(people: people, onRetry: () => ref.invalidate(familyStatusProvider)),
    ];

    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 720),
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [for (final c in children) c is PillDock ? c : MakeRoomForPill(child: c)]),
      ),
    );
  }

  static bool _calm(bool failed, List<Map<String, dynamic>> people) =>
      !failed &&
      people.isNotEmpty &&
      people.every((p) {
        final trip = p['trip'] as Map?;
        return trip?['open'] != true && trip?['status'] != 'sos' && trip?['status'] != 'alert';
      });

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
      if (_me != null) Marker(point: _me!, width: MapBadge.personSize, height: MapBadge.personSize, child: const _YouAreHere()),
    ];
    final firstOther = markers.isEmpty ? null : markers.first.point;
    if (firstOther == null) {
      // No location and nobody out: a map of some default city would be misleading.
      _mapReady = false;
      return _LocationOff(locating: _locating, onTurnOn: () => _locate(ask: true));
    }
    if (!_centredOnCircle && _me == null) {
      _centredOnCircle = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _mapReady && _me == null) _map.move(firstOther, 15);
      });
    }
    return FlutterMap(
      mapController: _map,
      options: MapOptions(
        initialCenter: _me ?? firstOther,
        // Start at the zoom we want: moving as the map becomes ready left it blank until touched.
        initialZoom: 15,
        // The mouse wheel scrolls the page rather than zooming the small map.
        interactionOptions: const InteractionOptions(flags: InteractiveFlag.all & ~InteractiveFlag.scrollWheelZoom),
        onMapReady: () => _mapReady = true,
      ),
      children: [
        const StreetTiles(),
        MarkerLayer(markers: markers),
        const MapCredit(),
      ],
    );
  }
}

class _Greeting extends StatelessWidget {
  final String firstName;
  final bool onTrip;
  final bool emergency;

  const _Greeting({required this.firstName, required this.onTrip, required this.emergency});

  String _timeGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final greeting = firstName.isEmpty ? '${_timeGreeting()}.' : '${_timeGreeting()}, $firstName.';
    return Padding(
      padding: const EdgeInsets.only(left: 2, top: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(
              greeting,
              style: AppFonts.display(const TextStyle(fontSize: 24, height: 1.15, fontWeight: FontWeight.w600, color: AppTokens.ink)),
            ),
          ),
          const SizedBox(height: 8),
          if (onTrip || emergency)
            Text(
              emergency
                  ? 'SOS active. Your circle can follow your location.'
                  : 'Your trip is live. Your circle can follow your route.',
              style: AppFonts.body(const TextStyle(fontSize: 13.5, height: 1.4, color: AppTokens.inkMuted)),
            )
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              decoration: BoxDecoration(color: AppTokens.skySoft, borderRadius: BorderRadius.circular(99)),
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(LucideIcons.eyeOff, size: 15, color: AppTokens.navy),
                  SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Nobody can see your location',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTokens.navy),
                    ),
                  ),
                ],
              ),
            ),
        ],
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
    final disconnected = travelling.where((p) => (p['trip'] as Map)['connectionLost'] == true);
    final locationOff = travelling.where((p) => (p['trip'] as Map)['locationOff'] == true);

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
      // An SOS comes before a missed check-in, and only an SOS is red.
      final p = help.firstWhere((p) => status(p) == 'sos', orElse: () => help.first);
      urgent = status(p) == 'sos';
      title = status(p) == 'sos' ? '${first(p)} sent an SOS' : '${first(p)} missed a check-in';
      body = 'Tap to see where they are now.';
      onTap = () => context.push('/family/person/${p['userId']}');
    } else if (disconnected.isNotEmpty) {
      final p = disconnected.first;
      title = 'No updates from ${first(p)}';
      body = 'Their connection may be offline. Last contact was at least 2 minutes ago.';
      onTap = () => context.push('/family/person/${p['userId']}');
    } else if (locationOff.isNotEmpty) {
      final p = locationOff.first;
      title = "Location is off on ${first(p)}'s phone";
      body = 'The map is not updating. They may have switched it off.';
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
/// In place of the map while Home has no position to show.
class _LocationOff extends StatelessWidget {
  final bool locating;
  final VoidCallback onTurnOn;

  const _LocationOff({required this.locating, required this.onTurnOn});

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: AppTokens.mint,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(LucideIcons.mapPinOff, size: 32, color: AppTokens.navy),
              const SizedBox(height: 10),
              Text(
                locating ? 'Finding where you are...' : 'Turn on location to see where you are.',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: locating ? null : onTurnOn,
                icon: const Icon(LucideIcons.locateFixed),
                label: const Text('Turn on location'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LiveMapCard extends StatelessWidget {
  final Widget map;
  final bool locating;
  final VoidCallback onCenter;

  /// Set in side mode, so the card matches the upright pill beside it; the map takes up the rest.
  final double? height;

  const _LiveMapCard({required this.map, required this.locating, required this.onCenter, this.height});

  @override
  Widget build(BuildContext context) {
    final mapView = Semantics(label: 'Map of you and anyone on a trip in your circles', child: map);
    return Container(
      height: height ?? 280,
      clipBehavior: Clip.antiAlias,
      decoration: AppTheme.cardDecoration(),
      child: Stack(
        children: [
          Positioned.fill(child: mapView),
          Positioned(
            top: 10,
            right: 10,
            child: TextButton.icon(
              onPressed: locating ? null : onCenter,
              style: TextButton.styleFrom(
                backgroundColor: AppTokens.surface,
                foregroundColor: AppTokens.navy,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                shape: const StadiumBorder(),
                textStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
              ),
              icon: const Icon(LucideIcons.locateFixed, size: 18),
              label: Text(locating ? 'Finding you' : 'Center map'),
            ),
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
  Widget build(BuildContext context) => Semantics(
    label: 'You are here',
    child: const ExcludeSemantics(child: MapBadge()),
  );
}

/// The first two people in your circles, then the things you reach for.
class _ShortcutRow extends StatelessWidget {
  final List<Map<String, dynamic>> people;
  final String fakeCallLabel;

  const _ShortcutRow({required this.people, required this.fakeCallLabel});

  @override
  Widget build(BuildContext context) {
    Widget icon(IconData data, Color tint) => Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
          child: Icon(data, color: AppTokens.navy, size: 20),
        );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
      decoration: AppTheme.cardDecoration(),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final p in people.take(2))
            _Shortcut(
              label: ((p['name'] as String?) ?? '').split(' ').first,
              hint: 'Open ${p['name']}',
              art: InitialsAvatar(name: (p['name'] as String?) ?? '', size: 44),
              onTap: () => context.push('/family/person/${p['userId']}'),
            ),
          _Shortcut(
            label: fakeCallLabel,
            art: icon(LucideIcons.phoneCall, AppTokens.accentSoft),
            onTap: () => context.push('/fake-call'),
          ),
          _Shortcut(
            label: 'Safe places',
            art: icon(LucideIcons.shieldCheck, AppTokens.skySoft),
            onTap: () => context.go('/places'),
          ),
          _Shortcut(
            label: 'Following',
            art: icon(LucideIcons.usersRound, AppTokens.lilacSoft),
            onTap: () => context.go('/following'),
          ),
        ],
      ),
    );
  }
}

class _Shortcut extends StatelessWidget {
  final String label;
  final String? hint;
  final Widget art;
  final VoidCallback onTap;

  const _Shortcut({required this.label, required this.art, required this.onTap, this.hint});

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Semantics(
        button: true,
        label: hint ?? label,
        excludeSemantics: true,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(
              children: [
                art,
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppTokens.ink),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The one route into the trip planner: search, or pick a place you have been to.
class _WhereToCard extends StatelessWidget {
  final List<Map<String, dynamic>> recent;
  final void Function(Map<String, dynamic>? place) onPick;

  final VoidCallback onNoDestination;

  const _WhereToCard({required this.recent, required this.onPick, required this.onNoDestination});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.heroDecoration(HeroTone.teal),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Where are you going?',
            style: AppFonts.display(const TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: Colors.white)),
          ),
          const SizedBox(height: 12),
          Semantics(
            button: true,
            label: 'Search destination. Start a trip',
            excludeSemantics: true,
            child: Material(
              color: AppTokens.surface,
              borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
              child: InkWell(
                borderRadius: BorderRadius.circular(AppTokens.fieldRadius),
                onTap: () => onPick(null),
                child: const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  child: Row(
                    children: [
                      Icon(LucideIcons.search, size: 20, color: AppTokens.navy),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text('Search destination', style: TextStyle(fontSize: 15, color: AppTokens.inkMuted)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (recent.isNotEmpty) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final place in recent)
                  ActionChip(
                    avatar: const Icon(LucideIcons.history, size: 16, color: AppTokens.navy),
                    label: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 200),
                      child: Text(place['label'] as String, overflow: TextOverflow.ellipsis),
                    ),
                    backgroundColor: AppTokens.surface,
                    shape: const StadiumBorder(),
                    onPressed: () => onPick(place),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: Colors.white,
              backgroundColor: Colors.transparent,
              side: BorderSide(color: Colors.white.withValues(alpha: 0.6)),
              minimumSize: const Size.fromHeight(48),
            ),
            onPressed: onNoDestination,
            icon: const Icon(LucideIcons.footprints, size: 18),
            label: const Text('Start without a destination'),
          ),
        ],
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
