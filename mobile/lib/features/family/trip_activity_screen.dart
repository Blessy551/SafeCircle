import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/providers/family_providers.dart';
import '../../core/theme/app_theme.dart';

/// Trips of everyone who shares with you: who is out right now, and what happened on each trip
/// (started, SOS, missed check-in, who responded, how it ended).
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
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => ref.invalidate(tripActivityProvider));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activity = ref.watch(tripActivityProvider);
    final trips = activity.valueOrNull;
    final t = Theme.of(context).textTheme;

    Widget body;
    if (trips == null && activity.hasError) {
      body = Center(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Could not load trip activity. ${activity.error}', textAlign: TextAlign.center, style: t.bodyMedium),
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
    } else if (trips == null) {
      body = const Center(child: CircularProgressIndicator(color: AppTokens.navy));
    } else {
      final live = trips.where((x) => (x['trip'] as Map)['open'] == true).toList();
      final earlier = trips.where((x) => (x['trip'] as Map)['open'] != true).toList();
      body = RefreshIndicator(
        onRefresh: () => ref.refresh(tripActivityProvider.future),
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            if (activity.hasError)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppTokens.accentSoft, borderRadius: BorderRadius.circular(14)),
                child: Text('Could not refresh. Showing the last update. ${activity.error}', style: t.bodyMedium),
              ),
            if (trips.isEmpty)
              Container(
                padding: const EdgeInsets.all(18),
                decoration: AppTheme.cardDecoration(),
                child: Text(
                  'No trips yet. When someone in your circle or family starts a trip, you will see it here with everything that happens on it.',
                  style: t.bodyMedium,
                ),
              ),
            if (live.isNotEmpty) ...[
              Padding(padding: const EdgeInsets.only(top: 8, bottom: 10), child: Text('On a trip now', style: t.titleLarge)),
              for (final item in live) ...[_TripCard(item: item), const SizedBox(height: 12)],
            ],
            if (earlier.isNotEmpty) ...[
              Padding(padding: const EdgeInsets.only(top: 16, bottom: 10), child: Text('Last 48 hours', style: t.titleLarge)),
              for (final item in earlier) ...[_TripCard(item: item), const SizedBox(height: 12)],
            ],
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Trip activity')),
      body: SafeArea(child: body),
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
                      via.map((v) => v == 'family' ? 'Family' : 'Circle').join(' and '),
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
                    needsHelp ? 'Open to call them or tell the family you are helping' : 'Open to see the live map',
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
