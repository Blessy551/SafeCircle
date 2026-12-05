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
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/sos_button.dart';
import '../../services/foreground/foreground_service.dart';
import '../../services/location/location_service.dart';

class LiveTripScreen extends ConsumerStatefulWidget {
  const LiveTripScreen({super.key});

  @override
  ConsumerState<LiveTripScreen> createState() => _LiveTripScreenState();
}

class _LiveTripScreenState extends ConsumerState<LiveTripScreen> {
  io.Socket? _socket;
  String _statusLabel = 'On trip';
  final List<String> _responderReplies = [];
  LatLng? _currentPos;
  bool _arriving = false;
  final _mapController = MapController();
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    final trip = ref.read(activeTripProvider);
    if (trip != null) {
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
      ref.read(checkinDueProvider.notifier).state = map['state'] == 'checkin_due';
      setState(() => _statusLabel = (map['label'] as String?) ?? _statusLabel);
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
    final trip = ref.read(activeTripProvider);
    if (trip == null) return;
    setState(() => _arriving = true);
    try {
      final api = ref.read(apiClientProvider);
      await api.request('POST', '/trips/${trip['_id']}/arrive');
      ref.read(locationBatchServiceProvider).stopTracking();
      await ForegroundTripService.stop();
      ref.read(activeTripProvider.notifier).state = null;
      if (mounted) context.go('/home');
    } finally {
      if (mounted) setState(() => _arriving = false);
    }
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
    final highContrast = ref.watch(highContrastProvider);
    final s = ref.watch(stringsProvider);

    if (trip == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Live trip')),
        body: Center(
          child: ElevatedButton(
            onPressed: () => context.go('/home'),
            child: const Text('Back to Home'),
          ),
        ),
      );
    }

    final dest = trip['destination'] as Map<String, dynamic>;
    final destLatLng = LatLng((dest['lat'] as num).toDouble(), (dest['lng'] as num).toDouble());
    final links = List<Map<String, dynamic>>.from((trip['shareLinks'] as List?) ?? []);
    final eta = DateTime.tryParse((trip['expectedArrival'] as String?) ?? '');
    final minsLeft = eta != null ? eta.difference(DateTime.now()).inMinutes.clamp(0, 999) : 0;
    final myPos = gps.position != null ? LatLng(gps.position!.latitude, gps.position!.longitude) : _currentPos;
    final path = gps.path.map((p) => LatLng(p.latitude, p.longitude)).toList();
    final gpsProblem = gps.status == GpsStatus.denied || gps.status == GpsStatus.serviceDisabled;

    return Scaffold(
      appBar: AppBar(title: const Text('Live trip')),
      floatingActionButton: SosButton(onPressed: () => context.push('/sos-countdown')),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (kIsWeb) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: AppTheme.cardDecoration(
                    highContrast: highContrast,
                    color: AppTokens.accentSoft,
                  ),
                  child: const Row(
                    children: [
                      Icon(LucideIcons.smartphone, color: AppTokens.ink),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Keep this page open and your screen on so your circle can follow you.',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.ink,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Container(
                padding: const EdgeInsets.all(16),
                decoration: AppTheme.cardDecoration(highContrast: highContrast),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$_statusLabel | $minsLeft minutes left',
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                    const SizedBox(height: 6),
                    Text('Destination: ${dest['label']}'),
                    const SizedBox(height: 10),
                    Semantics(
                      liveRegion: gpsProblem,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            gpsProblem ? LucideIcons.mapPinOff : LucideIcons.locateFixed,
                            size: 20,
                            color: AppTokens.navy,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              _gpsText(gps),
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: gpsProblem ? FontWeight.w800 : FontWeight.w600,
                                color: AppTokens.ink,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (gpsProblem) ...[
                      const SizedBox(height: 10),
                      OutlinedButton.icon(
                        onPressed: () => ref
                            .read(locationBatchServiceProvider)
                            .startTracking(trip['_id'] as String),
                        icon: const Icon(LucideIcons.rotateCcw),
                        label: const Text('Retry'),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (_responderReplies.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: AppTheme.cardDecoration(
                    highContrast: highContrast,
                    color: AppTokens.mintDeep,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _responderReplies
                        .map((msg) => Text(
                              msg,
                              style: const TextStyle(
                                color: AppTokens.navy,
                                fontWeight: FontWeight.w700,
                                fontSize: 18,
                              ),
                            ))
                        .toList(),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              Semantics(
                label: 'Live trip map heading to ${dest['label']}',
                child: Container(
                  height: 240,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: AppTokens.line, width: 1.5),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: myPos ?? destLatLng,
                      initialZoom: 15,
                      onMapReady: () => _mapReady = true,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: AppConfig.osmTileUrl,
                        userAgentPackageName: 'com.safecircle.app',
                      ),
                      if (path.length > 1)
                        PolylineLayer(
                          polylines: [
                            Polyline(points: path, strokeWidth: 4, color: AppTokens.navy),
                          ],
                        ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: destLatLng,
                            width: 36,
                            height: 36,
                            child: const Icon(LucideIcons.flag, color: AppTokens.navy),
                          ),
                          if (myPos != null)
                            Marker(
                              point: myPos,
                              width: 28,
                              height: 28,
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
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.mintDeep,
                  foregroundColor: AppTokens.navy,
                ),
                onPressed: _arriving ? null : _markArrivedSafe,
                icon: const Icon(LucideIcons.checkCircle),
                label: Text(_arriving ? 'Ending trip...' : s.markArrivedSafe),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _showShareLinks(links),
                      icon: const Icon(LucideIcons.share2),
                      label: Text(s.shareLinks),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => context.push('/fake-call'),
                      icon: const Icon(LucideIcons.phoneCall),
                      label: Text(s.fakeCall),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => context.push('/checkin'),
                icon: const Icon(LucideIcons.helpCircle),
                label: const Text('Answer check-in'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
