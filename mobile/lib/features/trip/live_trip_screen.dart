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

  @override
  void initState() {
    super.initState();
    final trip = ref.read(activeTripProvider);
    if (trip != null) {
      final dest = trip['destination'] as Map<String, dynamic>;
      _currentPos = LatLng(
        (dest['lat'] as num).toDouble(),
        (dest['lng'] as num).toDouble(),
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
      backgroundColor: AppTokens.butterLight,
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

  @override
  Widget build(BuildContext context) {
    final trip = ref.watch(activeTripProvider);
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
                    color: AppTokens.butter,
                  ),
                  child: const Row(
                    children: [
                      Icon(LucideIcons.smartphone, color: AppTokens.deepBrown),
                      SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Keep this page open and your screen on so your circle can follow you.',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.deepBrown,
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
                  ],
                ),
              ),
              const SizedBox(height: 12),
              if (_responderReplies.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: AppTheme.cardDecoration(
                    highContrast: highContrast,
                    color: AppTokens.lightGreen,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: _responderReplies
                        .map((msg) => Text(
                              msg,
                              style: const TextStyle(
                                color: AppTokens.forest,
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
                    border: Border.all(color: AppTokens.deepBrown, width: 2),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: FlutterMap(
                    options: MapOptions(
                      initialCenter: _currentPos ?? destLatLng,
                      initialZoom: 15,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: AppConfig.osmTileUrl,
                        userAgentPackageName: 'com.safecircle.app',
                      ),
                      MarkerLayer(
                        markers: [
                          Marker(
                            point: destLatLng,
                            width: 36,
                            height: 36,
                            child: const Icon(LucideIcons.flag, color: AppTokens.forest),
                          ),
                          if (_currentPos != null)
                            Marker(
                              point: _currentPos!,
                              width: 36,
                              height: 36,
                              child: const Icon(LucideIcons.navigation, color: AppTokens.deepBrown),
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
                  backgroundColor: AppTokens.lightGreen,
                  foregroundColor: AppTokens.forest,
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
