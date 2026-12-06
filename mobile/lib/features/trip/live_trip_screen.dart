import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/config/app_config.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/empty_state.dart';
import '../../services/location/location_service.dart';
import 'trip_actions.dart';
import 'trip_status_card.dart';

class LiveTripScreen extends ConsumerStatefulWidget {
  const LiveTripScreen({super.key});

  @override
  ConsumerState<LiveTripScreen> createState() => _LiveTripScreenState();
}

class _LiveTripScreenState extends ConsumerState<LiveTripScreen> {
  io.Socket? _socket;
  String? _status;
  final List<String> _responderReplies = [];
  LatLng? _currentPos;
  final _mapController = MapController();
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    final trip = ref.read(activeTripProvider);
    if (trip != null) {
      _status = trip['status'] as String?;
      final start = (trip['origin'] ?? trip['destination']) as Map<String, dynamic>;
      _currentPos = LatLng(
        (start['lat'] as num).toDouble(),
        (start['lng'] as num).toDouble(),
      );
      _connectSocket(trip['_id'] as String);
    }
  }

  void _connectSocket(String tripId) {
    final socket = io.io(
      AppConfig.apiBaseUrl,
      io.OptionBuilder().setTransports(['websocket']).disableAutoConnect().build(),
    );
    _socket = socket;
    socket.connect();
    socket.onConnect((_) {
      socket.emit('join_trip', {
        'tripId': tripId,
        'token': ref.read(apiClientProvider).accessToken,
      });
    });
    socket.on('status', (data) {
      if (!mounted) return;
      final map = data as Map<dynamic, dynamic>;
      final state = map['state'] as String?;
      ref.read(checkinDueProvider.notifier).state = state == 'checkin_due';
      if (state != null) setState(() => _status = state);
    });
    socket.on('ack', (data) {
      if (!mounted) return;
      final map = data as Map<dynamic, dynamic>;
      final name = (map['contactName'] as String?) ?? 'Responder';
      setState(() => _responderReplies.add('$name is on the way'));
    });
    socket.on('location', (data) {
      if (!mounted) return;
      final map = data as Map<dynamic, dynamic>;
      setState(() {
        _currentPos = LatLng(
          (map['lat'] as num).toDouble(),
          (map['lng'] as num).toDouble(),
        );
      });
    });
  }

  Future<void> _markArrivedSafe() async {
    await markTripArrived(ref);
    if (mounted) context.go('/home');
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

  @override
  void dispose() {
    _socket?.disconnect();
    _socket?.dispose();
    super.dispose();
  }

  String _gpsText(GpsState gps) {
    switch (gps.status) {
      case GpsStatus.on:
        final pos = gps.position;
        if (pos == null) return 'GPS on. Waiting for the first fix...';
        final sent = gps.lastSentAt;
        final ago = sent == null ? 'not sent yet' : 'sent ${DateTime.now().difference(sent).inSeconds} seconds ago';
        return 'GPS on, accurate to ${pos.accuracy.round()} m. Last location $ago.';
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
    ref.listen<AsyncValue<GpsState>>(gpsStateProvider, (_, next) {
      final pos = next.valueOrNull?.position;
      if (pos != null && _mapReady) {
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
    final myPos = gps.position != null ? LatLng(gps.position!.latitude, gps.position!.longitude) : _currentPos;
    final path = gps.path.map((p) => LatLng(p.latitude, p.longitude)).toList();

    final map = _TripMap(
      controller: _mapController,
      destination: destLatLng,
      destinationLabel: dest['label'] as String? ?? 'your destination',
      me: myPos,
      path: path,
      onReady: () => _mapReady = true,
    );

    final primary = <Widget>[
      if (kIsWeb) ...[
        const _Notice(
          icon: LucideIcons.smartphone,
          text: 'Keep this page open and your screen on so your circle can follow you.',
        ),
        const SizedBox(height: 12),
      ],
      TripStatusCard(
        trip: trip,
        status: _status,
        arrivedLabel: s.markArrivedSafe,
        onArrived: _markArrivedSafe,
      ),
    ];
    final secondary = <Widget>[
      _GpsCard(
        text: _gpsText(gps),
        problem: gps.status == GpsStatus.denied || gps.status == GpsStatus.serviceDisabled,
        onRetry: () => ref.read(locationBatchServiceProvider).startTracking(trip['_id'] as String),
      ),
      if (_responderReplies.isNotEmpty) ...[
        const SizedBox(height: 12),
        Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: AppTheme.cardDecoration(color: AppTokens.mintDeep),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final msg in _responderReplies)
                  Text(msg, style: const TextStyle(color: AppTokens.navy, fontWeight: FontWeight.w700, fontSize: 18)),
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
              SizedBox(width: 420, child: ListView(padding: const EdgeInsets.only(bottom: 120), children: details)),
            ],
          ),
        );
      case ScreenSize.tablet:
        // Map across the top, details in two columns underneath.
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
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
        // Edge-to-edge map over at least half the screen, details below.
        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            SizedBox(height: viewHeight * 0.55, child: map.copyWith(framed: false)),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: details),
            ),
          ],
        );
    }
  }
}

class _TripMap extends StatelessWidget {
  final MapController controller;
  final LatLng destination;
  final String destinationLabel;
  final LatLng? me;
  final List<LatLng> path;
  final VoidCallback onReady;
  final bool framed;

  const _TripMap({
    required this.controller,
    required this.destination,
    required this.destinationLabel,
    required this.me,
    required this.path,
    required this.onReady,
    this.framed = true,
  });

  _TripMap copyWith({required bool framed}) => _TripMap(
        controller: controller,
        destination: destination,
        destinationLabel: destinationLabel,
        me: me,
        path: path,
        onReady: onReady,
        framed: framed,
      );

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Live trip map heading to $destinationLabel',
      child: Container(
        decoration: framed
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(AppTokens.cardRadius),
                boxShadow: const [BoxShadow(color: AppTokens.shadow, offset: Offset(0, 8), blurRadius: 24)],
              )
            : null,
        clipBehavior: framed ? Clip.antiAlias : Clip.none,
        child: FlutterMap(
          mapController: controller,
          options: MapOptions(initialCenter: me ?? destination, initialZoom: 15, onMapReady: onReady),
          children: [
            TileLayer(urlTemplate: AppConfig.osmTileUrl, userAgentPackageName: 'com.safecircle.app'),
            if (path.length > 1)
              PolylineLayer(polylines: [Polyline(points: path, strokeWidth: 5, color: AppTokens.navy)]),
            MarkerLayer(
              markers: [
                Marker(
                  point: destination,
                  width: 40,
                  height: 40,
                  child: const Icon(LucideIcons.flag, color: AppTokens.navy, size: 30),
                ),
                if (me != null)
                  Marker(
                    point: me!,
                    width: 30,
                    height: 30,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTokens.accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppTokens.navy, width: 4),
                      ),
                    ),
                  ),
              ],
            ),
          ],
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
