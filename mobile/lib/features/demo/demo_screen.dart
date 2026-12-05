import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/ui_kit.dart';

class _Scenario {
  final String id;
  final String title;
  final String line;
  final IconData icon;

  const _Scenario(this.id, this.title, this.line, this.icon);
}

const _scenarios = [
  _Scenario('normal_trip', 'Normal trip', 'A fresh trip with live location shared.', LucideIcons.route),
  _Scenario('checkin_due', 'Check-in due', 'Arrival time passes, the app asks if you are safe.', LucideIcons.clock),
  _Scenario('missed_checkin', 'Missed check-in', 'No answer. Buddy is nudged, then the circle is alerted.', LucideIcons.bellRing),
  _Scenario('off_route', 'Off route', 'The trip drifts from the usual path.', LucideIcons.mapPinOff),
  _Scenario('sos', 'SOS', 'The SOS button is pressed. Everyone is alerted.', LucideIcons.siren),
  _Scenario('duress', 'Duress PIN', 'The duress PIN is entered. A silent SOS goes out.', LucideIcons.keyRound),
  _Scenario('arrived_safe', 'Arrived safe', 'The trip ends and the circle is told.', LucideIcons.badgeCheck),
  _Scenario('reset', 'Reset demo', 'Delete every demo trip and start clean.', LucideIcons.rotateCcw),
];

const _openStatuses = {'active', 'checkin_due', 'alert', 'sos'};

class DemoScreen extends ConsumerStatefulWidget {
  const DemoScreen({super.key});

  @override
  ConsumerState<DemoScreen> createState() => _DemoScreenState();
}

class _DemoScreenState extends ConsumerState<DemoScreen> {
  String? _running;
  String? _error;
  Map<String, dynamic>? _result;

  Future<void> _run(_Scenario sc) async {
    setState(() {
      _running = sc.id;
      _error = null;
    });
    try {
      final res = await ref.read(apiClientProvider).request('POST', '/demo/scenarios/${sc.id}');
      final trip = res['trip'] as Map<String, dynamic>?;
      final links = List<Map<String, dynamic>>.from((res['links'] as List?) ?? []);
      // Parent and brother run scenarios on Ananya's trips; only Ananya's own app tracks them.
      if (res['isOwnTrip'] != true) {
        setState(() => _result = res);
        return;
      }
      if (trip != null && _openStatuses.contains(trip['status'])) {
        ref.read(activeTripProvider.notifier).state = {
          ...trip,
          'shareLinks': [
            for (final l in links) {...l, 'contactName': l['name']},
          ],
          'contacts': <Map<String, dynamic>>[],
        };
      } else {
        ref.read(activeTripProvider.notifier).state = null;
      }
      setState(() => _result = res);
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _running = null);
    }
  }

  Future<void> _open(String url) => launchUrl(
        Uri.parse(url),
        mode: LaunchMode.externalApplication,
        webOnlyWindowName: '_blank',
      );

  Widget _resultCard(BuildContext context) {
    final res = _result!;
    final trip = res['trip'] as Map<String, dynamic>?;
    final links = List<Map<String, dynamic>>.from((res['links'] as List?) ?? []);
    final open = trip != null && _openStatuses.contains(trip['status']);
    final own = res['isOwnTrip'] == true;

    return Container(
      margin: const EdgeInsets.only(top: 16),
      padding: const EdgeInsets.all(18),
      decoration: AppTheme.cardDecoration(color: AppTokens.surface),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            liveRegion: true,
            child: Text(res['message'] as String? ?? '', style: Theme.of(context).textTheme.titleMedium),
          ),
          const SizedBox(height: 12),
          if (trip != null && !own)
            ElevatedButton.icon(
              onPressed: () => context.push('/family/person/${trip['userId']}'),
              icon: const Icon(LucideIcons.users),
              label: const Text("Open Ananya's trip"),
            ),
          if (open && own)
            ElevatedButton.icon(
              onPressed: () => context.push(trip['status'] == 'checkin_due' ? '/checkin' : '/live-trip'),
              icon: const Icon(LucideIcons.navigation),
              label: Text(trip['status'] == 'checkin_due' ? 'Answer the check-in' : 'Open live trip'),
            ),
          for (final l in links) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () => _open(l['url'] as String),
              icon: Icon(l['persona'] == 'parent' ? LucideIcons.heartHandshake : LucideIcons.userCheck),
              label: Text('See it as ${l['persona'] == 'parent' ? 'parent' : 'friend'} (${l['name']})'),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Test scenarios')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 32),
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: AppTheme.heroDecoration(),
              child: const Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Run a situation',
                          style: TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800),
                        ),
                        SizedBox(height: 6),
                        Text(
                          'Each one starts a fresh demo trip. Alerts are printed in the server console.',
                          style: TextStyle(color: Color(0xFFD6E0EC), fontSize: 14, height: 1.4),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(width: 14),
                  RingBadge(icon: LucideIcons.flaskConical, size: 64),
                ],
              ),
            ),
            if (_error != null)
              Container(
                margin: const EdgeInsets.only(top: 16),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: AppTokens.accentSoft, borderRadius: BorderRadius.circular(16)),
                child: Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700)),
              ),
            if (_result != null) _resultCard(context),
            const SectionTitle('Situations'),
            for (final sc in _scenarios) ...[
              Material(
                color: sc.id == 'reset' ? AppTokens.surface : AppTokens.mint,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _running != null ? null : () => _run(sc),
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        Container(
                          width: 46,
                          height: 46,
                          decoration: const BoxDecoration(color: AppTokens.surface, shape: BoxShape.circle),
                          child: Icon(
                            sc.icon,
                            color: sc.id == 'sos' || sc.id == 'duress' ? AppTokens.sosRed : AppTokens.navy,
                            size: 22,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(sc.title, style: t.titleMedium),
                              Text(sc.line, style: t.bodyMedium?.copyWith(fontSize: 14, height: 1.35)),
                            ],
                          ),
                        ),
                        _running == sc.id
                            ? const SizedBox(
                                width: 20,
                                height: 20,
                                child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTokens.navy),
                              )
                            : const Icon(LucideIcons.play, color: AppTokens.navy),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
            ],
          ],
        ),
      ),
    );
  }
}
