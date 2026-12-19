import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/widgets/route_map.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/map_credit.dart';
import '../../core/widgets/empty_state.dart';
import '../../services/location/location_service.dart';
import '../../services/trip_socket/trip_socket.dart';
import '../../services/web/web_bridge.dart';
import 'trip_actions.dart';
import 'trip_status_card.dart';
import '../../core/widgets/nav_pill_room.dart';


/// "Shared with: Family, Flatmates". An SOS goes to every circle, so then it says so. Under duress
/// the server shows the traveller the circles they picked, and this renders just that.
String? sharedWithText({
  required List<String> circleIds,
  required List<Map<String, dynamic>> circles,
  required String? status,
}) {
  // Never let an odd answer from the server break the live trip screen.
  final known = [for (final c in circles) if (c['id'] is String) c];
  final mine = [for (final c in known) c['id'] as String];
  if (circleIds.isEmpty && status != 'sos') return null;
  if (status == 'sos' || (mine.isNotEmpty && mine.every(circleIds.contains))) return 'Shared with: All your circles';
  final names = [for (final c in known) if (circleIds.contains(c['id'])) '${c['name'] ?? 'Circle'}'];
  if (names.isEmpty) return 'Shared with: ${circleIds.length == 1 ? '1 circle' : '${circleIds.length} circles'}';
  return 'Shared with: ${names.join(', ')}';
}

class LiveTripScreen extends ConsumerStatefulWidget {
  const LiveTripScreen({super.key});

  @override
  ConsumerState<LiveTripScreen> createState() => _LiveTripScreenState();
}

class _LiveTripScreenState extends ConsumerState<LiveTripScreen> {
  bool _changingBanner = false;

  Future<void> _toggleBanner() async {
    setState(() => _changingBanner = true);
    var ok = false;
    try {
      ok = await WebBridge.toggleTripBanner();
    } catch (error) {
      debugPrint('Could not change trip banner: ${error.runtimeType}');
    }
    if (!mounted) return;
    setState(() => _changingBanner = false);
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Trip notifications unavailable. Check browser permissions.')),
      );
    }
  }

  /// Where the map starts before the first live location arrives.
  LatLng? _startPos;
  final _mapController = MapController();
  bool _mapReady = false;

  /// True while the map keeps the user in view. A drag, pinch or scroll by the user turns it
  /// off so live updates never snap the map back mid-pan. Recenter turns it on again.
  bool _following = true;

  void _zoomBy(double delta) {
    if (!_mapReady) return;
    final camera = _mapController.camera;
    _mapController.move(camera.center, (camera.zoom + delta).clamp(_minZoom, _maxZoom));
  }

  void _recenter(LatLng target) {
    if (!_mapReady) return;
    setState(() => _following = true);
    _mapController.move(target, _mapController.camera.zoom);
  }

  void _onUserMovedMap() {
    if (_following) setState(() => _following = false);
  }

  @override
  void initState() {
    super.initState();
    final trip = ref.read(activeTripProvider);
    if (trip != null) {
      final start = trip['origin'] as Map<String, dynamic>?;
      if (start == null) return;
      _startPos = LatLng(
        (start['lat'] as num).toDouble(),
        (start['lng'] as num).toDouble(),
      );
    }
  }

  Future<void> _markArrivedSafe() async {
    final ended = await confirmSafeOnTrip(context, ref);
    if (ended && mounted) context.go('/home');
  }

  void _showShareLinks(List<Map<String, dynamic>> links) {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppTokens.background,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Share links', style: Theme.of(ctx).textTheme.titleLarge),
            const SizedBox(height: 12),
            ...links.map((link) => ListTile(
                  title: Text(link['contactName'] as String),
                  subtitle: Text(link['url'] as String),
                  trailing: ElevatedButton(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: link['url'] as String));
                      Navigator.pop(ctx);
                    },
                    child: const Text('Copy'),
                  ),
                )),
          ],
        ),
      ),
    );
  }

  String _gpsText(GpsState gps) {
    switch (gps.status) {
      case GpsStatus.on:
        final pos = gps.position;
        if (pos == null) return 'GPS on. Waiting for the first fix...';
        final sent = gps.lastSentAt;
        final upload = sent == null
            ? 'Waiting for upload confirmation.'
            : 'Last upload confirmed ${DateTime.now().difference(sent).inSeconds} seconds ago.';
        return 'GPS on, accurate to ${pos.accuracy.round()} m. $upload';
      case GpsStatus.starting:
        return 'Turning on GPS...';
      case GpsStatus.denied:
        return 'Location is blocked, so your circle cannot follow you. Allow location for this app, then tap Retry.';
      case GpsStatus.serviceDisabled:
        return 'Location is turned off on this device. Turn it on, then tap Retry.';
      case GpsStatus.off:
        return 'GPS is off for this trip.';
    }
  }

  @override
  Widget build(BuildContext context) {
    final trip = ref.watch(activeTripProvider);
    final gps = ref.watch(gpsStateProvider).valueOrNull ?? const GpsState();
    // The trip socket lives in TripRuntime; ignore anything left over from another trip.
    final socketState = ref.watch(tripSocketProvider);
    final live = socketState.tripId == trip?['_id'] ? socketState : const TripSocketState();
    ref.listen<AsyncValue<GpsState>>(gpsStateProvider, (_, next) {
      final pos = next.valueOrNull?.position;
      if (pos != null && _mapReady && _following) {
        _mapController.move(LatLng(pos.latitude, pos.longitude), _mapController.camera.zoom);
      }
    });
    final s = ref.watch(stringsProvider);

    if (trip == null) {
      return Scaffold(
        body: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: EmptyState(
                  title: 'No active trip',
                  body: 'Start a trip and your live map will show up here.',
                  action: ElevatedButton.icon(
                    onPressed: () => context.go('/start-trip'),
                    icon: const Icon(LucideIcons.navigation),
                    label: Text(s.startTrip),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final dest = trip['destination'] as Map<String, dynamic>;
    final destLatLng = LatLng((dest['lat'] as num).toDouble(), (dest['lng'] as num).toDouble());
    final links = List<Map<String, dynamic>>.from((trip['shareLinks'] as List?) ?? []);
    final sharedWith = sharedWithText(
      circleIds: [for (final id in (trip['circleIds'] as List?) ?? const []) '$id'],
      circles: ref.watch(circlesProvider).valueOrNull ?? const [],
      status: live.status ?? trip['status'] as String?,
    );
    final myPos = gps.position != null
        ? LatLng(gps.position!.latitude, gps.position!.longitude)
        : live.position ?? _startPos;
    final path = routeSegments(gps.path.map((p) => (
      point: LatLng(p.latitude, p.longitude), time: p.timestamp, accuracy: p.accuracy,
    )));

    final map = _TripMap(
      controller: _mapController,
      destination: destLatLng,
      emergency: trip['emergencySosId'] != null,
      destinationLabel: dest['label'] as String? ?? 'your destination',
      me: myPos,
      path: path,
      onReady: () => _mapReady = true,
      following: _following,
      onUserMoved: _onUserMovedMap,
      onZoomIn: () => _zoomBy(1),
      onZoomOut: () => _zoomBy(-1),
      onRecenter: () => _recenter(myPos ?? destLatLng),
    );

    final primary = <Widget>[
      if (kIsWeb) ...[
        const _Notice(
          icon: LucideIcons.smartphone,
          text: 'Keep this page open and your screen on so your circle can follow you.',
        ),
        if (WebBridge.tripBannerAvailable)
          TextButton.icon(
            onPressed: _changingBanner ? null : _toggleBanner,
            icon: const Icon(LucideIcons.bell, size: 16),
            label: Text(WebBridge.tripBannerEnabled ? 'Turn off trip notification' : 'Show trip status when minimised'),
          ),
        const SizedBox(height: 12),
      ],
      TripStatusCard(
        trip: trip,
        status: live.status ?? trip['status'] as String?,
        arrivedLabel: s.markArrivedSafe,
        onArrived: _markArrivedSafe,
      ),
      if (sharedWith != null) ...[
        const SizedBox(height: 8),
        Text(sharedWith, style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w700)),
      ],
    ];
    final secondary = <Widget>[
      _GpsCard(
        text: _gpsText(gps),
        problem: gps.status == GpsStatus.denied || gps.status == GpsStatus.serviceDisabled,
        onRetry: () => ref.read(locationBatchServiceProvider).startTracking(trip['_id'] as String),
      ),
      if (live.acks.isNotEmpty) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: AppTheme.cardDecoration(color: AppTokens.mintDeep),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final ack in live.acks)
                  Text('${ack.contactName} is on the way', style: const TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w700, fontSize: 18)),
              ],
            ),
          ),
        ),
      ],
      const SizedBox(height: 12),
      _ButtonPair(
        first: OutlinedButton.icon(
          onPressed: () => _showShareLinks(links),
          icon: const Icon(LucideIcons.share2),
          label: Text(s.shareLinks),
        ),
        second: OutlinedButton.icon(
          onPressed: () => context.push('/fake-call'),
          icon: const Icon(LucideIcons.phoneCall),
          label: Text(s.fakeCall),
        ),
      ),
    ];

    final details = [...primary, const SizedBox(height: 12), ...secondary];
    final viewHeight = MediaQuery.sizeOf(context).height;

    switch (context.screenSize) {
      case ScreenSize.desktop:
        // Map fills the left, details scroll on the right.
        return Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: map),
              const SizedBox(width: 16),
              SizedBox(width: 420, child: ListView(padding: const EdgeInsets.only(bottom: 24), children: details)),
            ],
          ),
        );
      case ScreenSize.tablet:
        // Map across the top, details in two columns underneath.
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: [
            SizedBox(height: viewHeight * 0.5, child: map),
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: primary)),
                const SizedBox(width: 16),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: secondary)),
              ],
            ),
          ],
        );
      case ScreenSize.mobile:
        if (trip['emergencySosId'] != null) {
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
            children: roomForPill([SizedBox(height: viewHeight * 0.42, child: map), const SizedBox(height: 12), ...details]),
          );
        }
        // Map-first layout: live map at the top, then a clean summary card and actions below.
        final eta = DateTime.tryParse((trip['expectedArrival'] as String?) ?? '')?.toLocal();
        final started = DateTime.tryParse((trip['createdAt'] as String?) ?? '')?.toLocal();
        double? progress;
        if (started != null && eta != null && eta.isAfter(started)) {
          final total = eta.difference(started).inSeconds;
          final elapsed = DateTime.now().difference(started).inSeconds;
          progress = (elapsed / total).clamp(0.05, 1.0);
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: roomForPill([
            SizedBox(height: viewHeight * 0.42, child: map),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: AppTheme.cardDecoration(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Eyebrow('On the way to'),
                            const SizedBox(height: 4),
                            Text(
                              dest['label'] as String? ?? 'Your trip',
                              style: AppFonts.display(const TextStyle(
                                fontSize: 24,
                                height: 1.1,
                                fontWeight: FontWeight.w600,
                                color: AppTokens.ink,
                              )),
                            ),
                          ],
                        ),
                      ),
                      if (eta != null) ...[
                        const SizedBox(width: 12),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            const Eyebrow('Due by'),
                            const SizedBox(height: 4),
                            Text(
                              MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(eta)),
                              style: AppFonts.heading(const TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: AppTokens.ink,
                              )),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                  if (progress != null) ...[
                    const SizedBox(height: 12),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 6,
                        color: AppTokens.coffee,
                        backgroundColor: AppTokens.accentSoft,
                      ),
                    ),
                  ],
                  if (sharedWith != null) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: AppTokens.mint,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          const Icon(LucideIcons.usersRound, size: 16, color: AppTokens.navy),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              sharedWith,
                              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTokens.ink),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            ...details,
          ]),
        );
    }
  }
}

class _TripMap extends StatelessWidget {
  final MapController controller;
  final LatLng destination;
  final String destinationLabel;
  final LatLng? me;
  final List<List<LatLng>> path;
  final bool emergency;
  final VoidCallback onReady;
  final bool following;
  final VoidCallback onUserMoved;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onRecenter;

  const _TripMap({
    required this.controller,
    required this.destination,
    required this.destinationLabel,
    required this.me,
    required this.path,
    required this.emergency,
    required this.onReady,
    required this.following,
    required this.onUserMoved,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onRecenter,
  });

  @override
  Widget build(BuildContext context) {
    if (emergency && me == null) {
      return const Center(child: Text('Waiting for GPS location.'));
    }
    return Semantics(
      label: emergency ? 'Live SOS map' : 'Live trip map heading to $destinationLabel',
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppTokens.cardRadius),
          boxShadow: const [BoxShadow(color: AppTokens.shadow, offset: Offset(0, 8), blurRadius: 24)],
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          children: [
            Positioned.fill(
              child: FlutterMap(
                mapController: controller,
                options: MapOptions(
                  initialCenter: me ?? destination,
                  initialZoom: 15,
                  minZoom: _minZoom,
                  maxZoom: _maxZoom,
                  onMapReady: onReady,
                  // Any drag, pinch or wheel zoom by the user stops auto-follow.
                  onPositionChanged: (_, hasGesture) {
                    if (hasGesture) onUserMoved();
                  },
                ),
                children: [
                  const StreetTiles(),
                  if (path.isNotEmpty)
                    PolylineLayer(polylines: [for (final line in path) Polyline(points: line, strokeWidth: 5, color: AppTokens.navy)]),
                  MarkerLayer(
                    markers: [
                      if (!emergency)
                        Marker(point: destination, width: 36, height: 36, child: const MapBadge(destination: true)),
                      if (me != null)
                        Marker(point: me!, width: 34, height: 34, child: MapBadge(sos: emergency)),
                    ],
                  ),
                  const MapCredit(),
                ],
              ),
            ),
            Positioned(
              right: 12,
              bottom: MapCredit.clearance,
              child: _MapControls(
                following: following,
                onZoomIn: onZoomIn,
                onZoomOut: onZoomOut,
                onRecenter: onRecenter,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

const double _minZoom = 3;
const double _maxZoom = 19;

/// Zoom and recenter buttons over the map. Each has a written label, never an icon alone.
class _MapControls extends StatelessWidget {
  final bool following;
  final VoidCallback onZoomIn;
  final VoidCallback onZoomOut;
  final VoidCallback onRecenter;

  const _MapControls({
    required this.following,
    required this.onZoomIn,
    required this.onZoomOut,
    required this.onRecenter,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        _MapControlButton(icon: LucideIcons.plus, label: 'Zoom in', onPressed: onZoomIn),
        const SizedBox(height: 8),
        _MapControlButton(icon: LucideIcons.minus, label: 'Zoom out', onPressed: onZoomOut),
        const SizedBox(height: 8),
        _MapControlButton(
          icon: LucideIcons.locateFixed,
          label: following ? 'Following you' : 'Recenter',
          highlighted: !following,
          onPressed: onRecenter,
        ),
      ],
    );
  }
}

class _MapControlButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onPressed;
  final bool highlighted;

  const _MapControlButton({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.highlighted = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: highlighted ? AppTokens.accent : AppTokens.surface,
      shape: const StadiumBorder(side: BorderSide(color: AppTokens.line, width: AppTokens.outlineWidth)),
      elevation: 2,
      shadowColor: AppTokens.shadow,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onPressed,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 20, color: AppTokens.ink),
                const SizedBox(width: 6),
                Text(label, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: AppTokens.ink)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GpsCard extends ConsumerWidget {
  final String text;
  final bool problem;
  final VoidCallback onRetry;

  const _GpsCard({required this.text, required this.problem, required this.onRetry});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(
        highContrast: ref.watch(highContrastProvider),
        color: problem ? AppTokens.accentSoft : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: problem,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(problem ? LucideIcons.mapPinOff : LucideIcons.locateFixed, size: 20, color: AppTokens.navy),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    text,
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: problem ? FontWeight.w800 : FontWeight.w600,
                      color: AppTokens.ink,
                    ),
                  ),
                ),
              ],
            ),
          ),
          if (problem) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(onPressed: onRetry, icon: const Icon(LucideIcons.rotateCcw), label: const Text('Retry')),
          ],
        ],
      ),
    );
  }
}

class _Notice extends StatelessWidget {
  final IconData icon;
  final String text;

  const _Notice({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: AppTheme.cardDecoration(color: AppTokens.accentSoft),
      child: Row(
        children: [
          Icon(icon, color: AppTokens.ink),
          const SizedBox(width: 10),
          Expanded(
            child: Text(text, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: AppTokens.ink)),
          ),
        ],
      ),
    );
  }
}

/// Two buttons side by side, stacked full width when there is not room.
class _ButtonPair extends StatelessWidget {
  final Widget first;
  final Widget second;

  const _ButtonPair({required this.first, required this.second});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth < 420
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [first, const SizedBox(height: 10), second],
            )
          : Row(
              children: [Expanded(child: first), const SizedBox(width: 10), Expanded(child: second)],
            ),
    );
  }
}
