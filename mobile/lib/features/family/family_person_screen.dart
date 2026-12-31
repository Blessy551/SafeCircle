import 'dart:async';
import '../../core/navigation/go_home.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/widgets/route_map.dart';
import '../../core/lifecycle/app_on_screen.dart';
import '../../core/providers/app_providers.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/map_credit.dart';
import '../../core/widgets/nav_pill_room.dart';

/// Live view of a circle member's trip, refreshed every few seconds.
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
  bool _responding = false;
  String? _respondError;
  bool _loading = false;

  /// Where the map was last moved to. It only follows a new position, so a viewer who
  /// panned away is not pulled back on every refresh.
  LatLng? _followed;

  @override
  void initState() {
    super.initState();
    _load();
    _timer = Timer.periodic(const Duration(seconds: 6), (_) {
      if (appOnScreen()) _load();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _load() async {
    // On a slow connection the next tick must not start a second request.
    if (_loading) return;
    _loading = true;
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/family/people/${widget.userId}/trip');
      if (!mounted) return;
      setState(() {
        _data = res;
        _error = null;
      });
      final last = (res['trip'] as Map?)?['lastLocation'] as Map?;
      if (last != null && _mapReady) {
        final at = LatLng((last['lat'] as num).toDouble(), (last['lng'] as num).toDouble());
        if (at != _followed) {
          _followed = at;
          _map.move(at, _map.camera.zoom);
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      _loading = false;
    }
  }

  /// Tells the traveller and the rest of the circle how you are helping.
  Future<void> _respond(String action) async {
    setState(() {
      _responding = true;
      _respondError = null;
    });
    try {
      await ref.read(apiClientProvider).request('POST', '/family/people/${widget.userId}/respond', body: {'action': action});
      await _load();
    } catch (e) {
      if (mounted) setState(() => _respondError = e.toString());
    } finally {
      if (mounted) setState(() => _responding = false);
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
    final name = data?['name'] as String? ?? 'Circle member';
    final trip = data?['trip'] as Map<String, dynamic>?;
    final phone = data?['phone'] as String?;
    // Their duress PIN was used: a call could tell whoever is with them that help is coming.
    final silent = trip?['silent'] == true;

    return Scaffold(
      appBar: AppBar(title: Text(name), leading: const BackHomeButton()),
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
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: roomForPill([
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
                          silent
                              ? '$name sent a silent SOS and may be in danger. Do not call or text them. Call 112.'
                              : trip['status'] == 'sos'
                                  ? '$name pressed SOS. Call them now.'
                                  : '$name has not confirmed arrival. Call or message them.',
                          style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: AppTheme.heroDecoration(HeroTone.green),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Eyebrow(name, color: Colors.white),
                        const SizedBox(height: 6),
                        Text(
                          personStatusText({'trip': trip}),
                          style: AppFonts.display(const TextStyle(color: Colors.white, fontSize: 24, height: 1.15, fontWeight: FontWeight.w600)),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          trip == null
                              ? '$name has no trip in the last 12 hours.'
                              : trip['lastLocation'] != null
                                  ? 'Last update ${agoText((trip['lastLocation'] as Map)['ts'] as String?)}'
                                  : 'Waiting for the first location.',
                          style: const TextStyle(color: AppTokens.onNavyMuted, fontSize: 15),
                        ),
                        if (trip?['connectionLost'] == true)
                          const Text('No contact for at least 2 minutes. Location may be out of date.',
                              style: TextStyle(color: Colors.white))
                        else if (trip?['locationOff'] == true)
                          const Text('Location is off on their phone, so the map is not updating.',
                              style: TextStyle(color: Colors.white)),
                        if (silent) ...[
                          const SizedBox(height: 14),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(backgroundColor: AppTokens.sosRed),
                            onPressed: () => _call('112', '112'),
                            icon: const Icon(LucideIcons.phone),
                            label: const Text('Call 112'),
                          ),
                        ] else if (phone != null) ...[
                          const SizedBox(height: 14),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: AppTokens.navy),
                            onPressed: () => _call(name, phone),
                            icon: const Icon(LucideIcons.phone),
                            label: Text('Call $name'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (trip != null && trip['open'] == true) ...[
                    const SizedBox(height: 16),
                    _RespondCard(
                      name: name,
                      urgent: trip['status'] == 'sos' || trip['status'] == 'alert',
                      responses: List<Map<String, dynamic>>.from((data['responses'] as List?) ?? []),
                      busy: _responding,
                      error: _respondError,
                      onRespond: _respond,
                    ),
                  ],
                  if (trip != null) ...[
                    const SizedBox(height: 16),
                    _TripMap(
                      controller: _map,
                      trip: trip,
                      path: List<Map<String, dynamic>>.from((data['path'] as List?) ?? []),
                      onReady: () => _mapReady = true,
                    ),
                    const SizedBox(height: 10),
                    if (trip['emergency'] != true)
                      Text(
                        tripHasDestination(trip) ? 'Destination: ${(trip['destination'] as Map)['label']}' : 'No destination set',
                        style: t.bodyMedium,
                      ),
                  ],
                ]),
              ),
      ),
    );
  }
}

/// "I am on my way / checking / reached them", visible to the traveller and everyone who follows them.
class _RespondCard extends StatelessWidget {
  final String name;
  final bool urgent;
  final List<Map<String, dynamic>> responses;
  final bool busy;
  final String? error;
  final void Function(String action) onRespond;

  const _RespondCard({
    required this.name,
    required this.urgent,
    required this.responses,
    required this.busy,
    required this.error,
    required this.onRespond,
  });

  static const _labels = {
    'on_my_way': 'I am on my way',
    'checking': 'I am checking on them',
    'reached': 'I have reached them',
  };

  static String _summary(Map<String, dynamic> r) {
    final you = r['isYou'] == true;
    final who = you ? 'You' : r['name'];
    final text = switch (r['kind']) {
      'on_my_way' => you ? 'are on the way' : 'is on the way',
      'checking' => you ? 'are checking on them' : 'is checking on them',
      _ => you ? 'have reached them' : 'has reached them',
    };
    return '$who $text, ${agoText(r['at'] as String?)}';
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final mine = responses.where((r) => r['isYou'] == true).map((r) => r['kind'] as String).firstOrNull;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(urgent ? 'Let $name know you are helping' : 'Respond to $name', style: t.titleMedium),
          const SizedBox(height: 4),
          Text('$name and everyone else following this trip will see your answer.', style: t.bodyMedium),
          const SizedBox(height: 12),
          for (final entry in _labels.entries) ...[
            entry.key == mine
                ? ElevatedButton.icon(
                    onPressed: busy ? null : () => onRespond(entry.key),
                    icon: const Icon(LucideIcons.check),
                    label: Text(entry.value),
                  )
                : OutlinedButton(
                    onPressed: busy ? null : () => onRespond(entry.key),
                    child: Text(entry.value),
                  ),
            const SizedBox(height: 8),
          ],
          if (error != null)
            Semantics(
              liveRegion: true,
              child: Text(error!, style: const TextStyle(color: AppTokens.ink, fontWeight: FontWeight.w700)),
            ),
          if (responses.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('Who is helping', style: t.titleMedium?.copyWith(fontSize: 16)),
            const SizedBox(height: 6),
            for (final r in responses)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Text(
                  _summary(r),
                  style: t.bodyMedium,
                ),
              ),
          ],
        ],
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
    final dest = trip['emergency'] == true || !tripHasDestination(trip) ? null : ll(trip['destination'] as Map);
    final last = trip['lastLocation'] as Map?;
    final centre = last != null ? ll(last) : dest;
    final lines = routeSegments(path.map((p) => (
      point: ll(p), time: DateTime.tryParse(p['ts'] as String? ?? ''),
      accuracy: (p['accuracy'] as num?)?.toDouble() ?? 0.0,
    )));
    final sos = trip['status'] == 'sos';
    if (centre == null) {
      return const Center(child: Text('Waiting for GPS location.'));
    }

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
            initialCenter: centre,
            initialZoom: 15,
            onMapReady: onReady,
          ),
          children: [
            const StreetTiles(),
            if (lines.isNotEmpty)
              PolylineLayer(polylines: [for (final line in lines) Polyline(points: line, strokeWidth: 4, color: AppTokens.navy)]),
            MarkerLayer(
              markers: [
                if (dest != null)
                  Marker(point: dest, width: 36, height: 36, child: const MapBadge(destination: true)),
                if (last != null)
                  Marker(
                    point: ll(last),
                    width: MapBadge.personSize,
                    height: MapBadge.personSize,
                    child: MapBadge(sos: sos, bearing: travelBearing(lines, ll(last))),
                  ),
              ],
            ),
            const MapCredit(),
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
