import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/lifecycle/app_on_screen.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/widgets/route_map.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/map_credit.dart';
import '../../core/widgets/nav_pill_room.dart';

/// The "Following" tab: everyone who shares their trips with you. Who is out right now (on one
/// map and as cards), and what happened on each trip (started, SOS, missed check-in, who
/// responded, how it ended). Lives in the app shell, so the shell supplies the header.
class TripActivityScreen extends ConsumerStatefulWidget {
  const TripActivityScreen({super.key});

  @override
  ConsumerState<TripActivityScreen> createState() => _TripActivityScreenState();
}

class _TripActivityScreenState extends ConsumerState<TripActivityScreen> {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!appOnScreen()) return;
      ref.invalidate(tripActivityProvider);
      ref.invalidate(familyStatusProvider);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.invalidate(familyStatusProvider);
    ref.invalidate(tripActivityProvider);
    await ref.read(tripActivityProvider.future);
  }

  @override
  Widget build(BuildContext context) {
    final activity = ref.watch(tripActivityProvider);
    final trips = activity.valueOrNull;
    final t = Theme.of(context).textTheme;

    if (trips == null && activity.hasError) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Could not load trips. ${activity.error}', textAlign: TextAlign.center, style: t.bodyMedium),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => ref.invalidate(tripActivityProvider),
                icon: const Icon(LucideIcons.rotateCcw),
                label: const Text('Try again'),
              ),
            ],
          ),
        ),
      );
    }
    if (trips == null) return const Center(child: CircularProgressIndicator(color: AppTokens.navy));

    // One card and one pin per person: the server lists the most urgent, newest trip first.
    final seen = <String>{};
    final live = trips
        .where((x) => (x['trip'] as Map)['open'] == true)
        .where((x) => seen.add((x['person'] as Map)['userId'] as String))
        .toList();
    final earlier = trips.where((x) => (x['trip'] as Map)['open'] != true).toList();
    final liveIds = live.map((x) => (x['person'] as Map)['userId'] as String).toSet();
    // Everyone you follow who is not out right now.
    final quiet = (ref.watch(familyStatusProvider).valueOrNull ?? const <Map<String, dynamic>>[])
        .where((p) => !liveIds.contains(p['userId']))
        .map((p) => p['name'] as String? ?? '')
        .where((n) => n.isNotEmpty)
        .toList();

    return RefreshIndicator(
      onRefresh: _refresh,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          PageWidth(
            maxWidth: 720,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: roomForPill([
                HeroCard(
                  tone: HeroTone.green,
                  eyebrow: 'Following',
                  title: 'On a trip now',
                  body: live.isEmpty
                      ? 'Nobody you follow is on a trip right now.'
                      : '${live.length} ${live.length == 1 ? 'person is' : 'people are'} on a trip. Tap a card to follow along or help.',
                ),
                if (activity.hasError)
                  Container(
                    margin: const EdgeInsets.only(top: 12),
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: AppTokens.accentSoft, borderRadius: BorderRadius.circular(14)),
                    child: Text('Could not refresh. Showing the last update. ${activity.error}', style: t.bodyMedium),
                  ),
                const SizedBox(height: 12),
                _OverviewMap(live: live),
                for (final item in live) ...[const SizedBox(height: 12), _TripCard(item: item)],
                if (quiet.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Text('Not on a trip', style: t.titleMedium),
                  const SizedBox(height: 4),
                  Text(quiet.join(', '), style: t.bodyMedium),
                ],
                if (earlier.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  const SectionLabel('Last 48 hours'),
                  for (final item in earlier) ...[const SizedBox(height: 12), _TripCard(item: item)],
                ],
              ]),
            ),
          ),
        ],
      ),
    );
  }
}

/// One map with a marker for each person who is on a trip and has shared a position.
class _OverviewMap extends StatelessWidget {
  final List<Map<String, dynamic>> live;

  const _OverviewMap({required this.live});

  @override
  Widget build(BuildContext context) {
    LatLng ll(Map m) => LatLng((m['lat'] as num).toDouble(), (m['lng'] as num).toDouble());
    final located = live.where((x) => (x['trip'] as Map)['lastLocation'] != null).toList();
    if (located.isEmpty) return const SizedBox.shrink();
    final points = [for (final x in located) ll((x['trip'] as Map)['lastLocation'] as Map)];
    // A new set of people re-fits the view; position updates move markers without resetting the camera.
    final key = ValueKey(located.map((x) => (x['person'] as Map)['userId']).join(','));

    return Semantics(
      label: 'Map of ${located.length} people on a trip',
      child: Container(
        height: 280,
        decoration: AppTheme.cardDecoration(),
        clipBehavior: Clip.antiAlias,
        child: FlutterMap(
          key: key,
          options: MapOptions(
            initialCenter: points.first,
            initialZoom: 14,
            initialCameraFit: points.length > 1
                ? CameraFit.coordinates(coordinates: points, padding: const EdgeInsets.all(48), maxZoom: 15)
                : null,
          ),
          children: [
            const StreetTiles(),
            MarkerLayer(
              markers: [
                for (final x in located)
                  Marker(
                    point: ll((x['trip'] as Map)['lastLocation'] as Map),
                    width: 44,
                    height: 44,
                    child: _PersonMarker(
                      name: (x['person'] as Map)['name'] as String? ?? '',
                      sos: (x['trip'] as Map)['status'] == 'sos',
                      onTap: () => context.push('/family/person/${(x['person'] as Map)['userId']}'),
                    ),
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

class _PersonMarker extends StatelessWidget {
  final String name;
  final bool sos;
  final VoidCallback onTap;

  const _PersonMarker({required this.name, required this.sos, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final initials = name.split(' ').where((w) => w.isNotEmpty).take(2).map((w) => w[0]).join();
    return Semantics(
      button: true,
      label: '$name on the map. Open details.',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            // Red is reserved for SOS.
            color: sos ? AppTokens.sosRed : AppTokens.surface,
            shape: BoxShape.circle,
            border: Border.all(color: AppTokens.navy, width: 3),
          ),
          child: Text(
            initials,
            style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: sos ? Colors.white : AppTokens.navy),
          ),
        ),
      ),
    );
  }
}

class _TripCard extends StatelessWidget {
  final Map<String, dynamic> item;

  const _TripCard({required this.item});

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final person = item['person'] as Map<String, dynamic>;
    final trip = item['trip'] as Map<String, dynamic>;
    final events = List<Map<String, dynamic>>.from((item['events'] as List?) ?? []);
    final name = person['name'] as String? ?? '';
    final via = List<String>.from((person['via'] as List?) ?? []);
    final status = trip['status'] as String?;
    final sos = status == 'sos';
    final needsHelp = sos || status == 'alert';
    final open = trip['open'] == true;
    final last = trip['lastLocation'] as Map?;
    final dest = (trip['destination'] as Map?)?['label'] ?? '';

    final Color bg = sos ? AppTokens.sosRed : needsHelp ? AppTokens.navy : AppTokens.surface;
    final Color fg = needsHelp ? Colors.white : AppTokens.ink;
    final Color muted = needsHelp ? Colors.white70 : AppTokens.inkMuted;

    return Semantics(
      button: true,
      label: '$name. ${trip['statusLabel']} to $dest. Open details.',
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(AppTokens.cardRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppTokens.cardRadius),
          onTap: () => context.push('/family/person/${person['userId']}'),
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: needsHelp ? null : AppTheme.cardDecoration(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(name, style: t.titleLarge?.copyWith(color: fg))),
                    Text(
                      via.isEmpty ? '' : 'Circle',
                      style: TextStyle(color: muted, fontSize: 13, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  '${trip['statusLabel']} ${open ? 'to' : 'at'} $dest',
                  style: TextStyle(color: fg, fontSize: 16, fontWeight: FontWeight.w800),
                ),
                if (open && last != null)
                  Text('Updated ${agoText(last['ts'] as String?)}', style: TextStyle(color: muted, fontSize: 13)),
                if (open && last == null)
                  Text('Waiting for the first location.', style: TextStyle(color: muted, fontSize: 13)),
                const SizedBox(height: 12),
                for (final e in events) _EventRow(event: e, onDark: needsHelp),
                if (open) ...[
                  const SizedBox(height: 8),
                  Text(
                    trip['silent'] == true
                        ? 'Do not call or text them. Open to see where they are'
                        : needsHelp
                            ? 'Open to call them or tell the others you are helping'
                            : 'Open to see the live map',
                    style: TextStyle(color: fg, fontWeight: FontWeight.w800, fontSize: 14),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _EventRow extends StatelessWidget {
  final Map<String, dynamic> event;
  final bool onDark;

  const _EventRow({required this.event, required this.onDark});

  @override
  Widget build(BuildContext context) {
    final type = event['type'] as String? ?? '';
    final icon = switch (type) {
      'sos' => LucideIcons.siren,
      'missed_checkin' => LucideIcons.bellRing,
      'response' => LucideIcons.users,
      'arrived' => LucideIcons.badgeCheck,
      'cancelled' || 'expired' => LucideIcons.flag,
      _ => LucideIcons.navigation,
    };
    final fg = onDark ? Colors.white : AppTokens.ink;
    final muted = onDark ? Colors.white70 : AppTokens.inkMuted;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            // Red is reserved for SOS.
            child: Icon(icon, size: 18, color: onDark ? Colors.white : (type == 'sos' ? AppTokens.sosRed : AppTokens.navy)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(event['text'] as String? ?? '', style: TextStyle(color: fg, fontSize: 15, fontWeight: FontWeight.w600)),
                Text(agoText(event['at'] as String?), style: TextStyle(color: muted, fontSize: 12)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
