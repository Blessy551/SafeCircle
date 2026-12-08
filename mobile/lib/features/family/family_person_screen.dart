import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/app_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';

/// Live view of one family member's trip, refreshed every few seconds.
class FamilyPersonScreen extends ConsumerStatefulWidget {
  final String userId;

  const FamilyPersonScreen({super.key, required this.userId});

  @override
  ConsumerState<FamilyPersonScreen> createState() => _FamilyPersonScreenState();
}

class _FamilyPersonScreenState extends ConsumerState<FamilyPersonScreen> {
  Map<String, dynamic>? _data;
  String? _error;
  Timer? _timer;
  final _map = MapController();
  bool _mapReady = false;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) => _load());
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/family/people/${widget.userId}/trip');
      if (!mounted) return;
      setState(() {
        _data = res;
        _error = null;
      });
      final last = (res['trip'] as Map?)?['lastLocation'] as Map?;
      if (last != null && _mapReady) {
        _map.move(LatLng((last['lat'] as num).toDouble(), (last['lng'] as num).toDouble()), _map.camera.zoom);
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  /// Phones dial straight away. A laptop has nothing to handle `tel:`, so it gets the number
  /// to copy instead.
  Future<void> _call(String name, String phone) async {
    final isPhone = defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS;
    if (isPhone && await launchUrl(Uri(scheme: 'tel', path: phone))) return;
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (_) => _PhoneNumberDialog(name: name, phone: phone));
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final t = Theme.of(context).textTheme;
    final name = data?['name'] as String? ?? 'Family member';
    final trip = data?['trip'] as Map<String, dynamic>?;
    final phone = data?['phone'] as String?;

    return Scaffold(
      appBar: AppBar(title: Text(name)),
      body: SafeArea(
        child: data == null
            ? Center(
                child: _error != null
                    ? Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(_error!, textAlign: TextAlign.center),
                            const SizedBox(height: 12),
                            OutlinedButton.icon(
                              onPressed: () {
                                setState(() => _error = null);
                                _load();
                              },
                              icon: const Icon(LucideIcons.rotateCcw),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      )
                    : const CircularProgressIndicator(color: AppTokens.navy),
              )
            : ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
                children: [
                  if (trip != null && (trip['status'] == 'sos' || trip['status'] == 'alert'))
                    Container(
                      margin: const EdgeInsets.only(bottom: 14),
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: trip['status'] == 'sos' ? AppTokens.sosRed : AppTokens.navy,
                        borderRadius: BorderRadius.circular(AppTokens.cardRadius),
                      ),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          trip['status'] == 'sos'
                              ? '$name pressed SOS. Call them now.'
                              : '$name has not confirmed arrival. Call or message them.',
                          style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: AppTheme.heroDecoration(),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          personStatusText({'trip': trip}),
                          style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          trip == null
                              ? '$name has no trip in the last 12 hours.'
                              : trip['lastLocation'] != null
                                  ? 'Last update ${agoText((trip['lastLocation'] as Map)['ts'] as String?)}'
                                  : 'Waiting for the first location.',
                          style: const TextStyle(color: Color(0xFFD6E0EC), fontSize: 15),
                        ),
                        if (phone != null) ...[
                          const SizedBox(height: 14),
                          ElevatedButton.icon(
                            onPressed: () => _call(name, phone),
                            icon: const Icon(LucideIcons.phone),
                            label: Text('Call $name'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trip != null) ...[
                    const SizedBox(height: 16),
                    _TripMap(
                      controller: _map,
                      trip: trip,
                      path: List<Map<String, dynamic>>.from((data['path'] as List?) ?? []),
                      onReady: () => _mapReady = true,
                    ),
                    const SizedBox(height: 10),
                    Text('Destination: ${(trip['destination'] as Map)['label']}', style: t.bodyMedium),
                  ],
                ],
              ),
      ),
    );
  }
}

class _TripMap extends StatelessWidget {
  final MapController controller;
  final Map<String, dynamic> trip;
  final List<Map<String, dynamic>> path;
  final VoidCallback onReady;

  const _TripMap({required this.controller, required this.trip, required this.path, required this.onReady});

  @override
  Widget build(BuildContext context) {
    LatLng ll(Map m) => LatLng((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
    final dest = ll(trip['destination'] as Map);
    final last = trip['lastLocation'] as Map?;
    final points = path.map(ll).toList();
    final sos = trip['status'] == 'sos';

    return Semantics(
      label: last != null
          ? 'Map. Last known position ${(last['lat'] as num).toStringAsFixed(4)}, ${(last['lng'] as num).toStringAsFixed(4)}'
          : 'Map of the destination',
      child: Container(
        height: 300,
        decoration: AppTheme.cardDecoration(),
        clipBehavior: Clip.antiAlias,
        child: FlutterMap(
          mapController: controller,
          options: MapOptions(
            initialCenter: last != null ? ll(last) : dest,
            initialZoom: 15,
            onMapReady: onReady,
          ),
          children: [
            TileLayer(urlTemplate: AppConfig.osmTileUrl, userAgentPackageName: 'com.safecircle.app'),
            if (points.length > 1)
              PolylineLayer(polylines: [Polyline(points: points, strokeWidth: 4, color: AppTokens.navy)]),
            MarkerLayer(
              markers: [
                Marker(point: dest, width: 32, height: 32, child: const Icon(LucideIcons.flag, color: AppTokens.navy)),
                if (last != null)
                  Marker(
                    point: ll(last),
                    width: 28,
                    height: 28,
                    child: Container(
                      decoration: BoxDecoration(
                        color: sos ? AppTokens.sosRed : AppTokens.accent,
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

class _PhoneNumberDialog extends StatefulWidget {
  final String name;
  final String phone;

  const _PhoneNumberDialog({required this.name, required this.phone});

  @override
  State<_PhoneNumberDialog> createState() => _PhoneNumberDialogState();
}

class _PhoneNumberDialogState extends State<_PhoneNumberDialog> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.phone));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Call ${widget.name}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('This device cannot place calls. Dial this number from your phone.'),
          const SizedBox(height: 12),
          SelectableText(
            widget.phone,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppTokens.ink),
          ),
          Semantics(
            liveRegion: true,
            child: Text(_copied ? 'Number copied.' : '', style: const TextStyle(color: AppTokens.inkMuted)),
          ),
        ],
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
        ElevatedButton.icon(
          onPressed: _copy,
          icon: Icon(_copied ? LucideIcons.check : LucideIcons.copy),
          label: Text(_copied ? 'Copied' : 'Copy number'),
        ),
      ],
    );
  }
}
