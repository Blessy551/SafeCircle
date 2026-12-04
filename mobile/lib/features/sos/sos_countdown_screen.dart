import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:vibration/vibration.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/outbox/outbox_service.dart';

class SosCountdownScreen extends ConsumerStatefulWidget {
  const SosCountdownScreen({super.key});

  @override
  ConsumerState<SosCountdownScreen> createState() => _SosCountdownScreenState();
}

class _SosCountdownScreenState extends ConsumerState<SosCountdownScreen> {
  int _secondsLeft = 5;
  Timer? _timer;
  bool _sent = false;
  bool _cancelled = false;
  bool _isOffline = false;
  final _pinCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _startCountdown();
  }

  void _startCountdown() {
    Vibration.vibrate(duration: 400);
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_secondsLeft <= 1) {
        t.cancel();
        _dispatchSos(triggeredBy: 'button');
      } else {
        setState(() => _secondsLeft--);
        Vibration.vibrate(duration: 200);
      }
    });
  }

  Future<void> _dispatchSos({required String triggeredBy, bool silentUi = false}) async {
    final trip = ref.read(activeTripProvider);
    final tripId = (trip?['_id'] as String?) ?? 'none';

    Map<String, dynamic>? loc;
    try {
      final pos = await Geolocator.getCurrentPosition();
      loc = {'lat': pos.latitude, 'lng': pos.longitude};
    } catch (_) {}

    final conn = await Connectivity().checkConnectivity();
    final offline = conn.every((c) => c == ConnectivityResult.none);

    if (trip != null) {
      await ref.read(outboxServiceProvider).enqueue(
            OutboxEntry(
              id: const Uuid().v4(),
              type: 'sos',
              payload: {
                'tripId': tripId,
                'triggeredBy': triggeredBy,
                if (loc != null) 'location': loc,
              },
              createdAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
    }

    if (offline && !silentUi) {
      await _openSmsFallback(trip, loc);
    }

    if (mounted && !silentUi) {
      setState(() {
        _sent = true;
        _isOffline = offline;
      });
    }
  }

  Future<void> _openSmsFallback(Map<String, dynamic>? trip, Map<String, dynamic>? loc) async {
    final contacts = List<Map<String, dynamic>>.from((trip?['contacts'] as List?) ?? []);
    final phones = contacts.map((c) => c['phone'] as String).where((p) => p.isNotEmpty).join(',');
    if (phones.isEmpty) return;

    final coordText = loc != null
        ? 'https://www.openstreetmap.org/?mlat=${loc['lat']}&mlon=${loc['lng']}'
        : 'location unavailable';
    final body = Uri.encodeComponent('SafeCircle SOS: I need help. My location: $coordText');
    final uri = Uri.parse('sms:$phones?body=$body');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _handleCancel() async {
    final duressPin = ref.read(duressPinProvider);
    if (duressPin != null && duressPin.isNotEmpty) {
      final entered = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Enter PIN to cancel'),
          content: TextField(
            controller: _pinCtrl,
            obscureText: true,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'PIN'),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Back')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, _pinCtrl.text.trim()),
              child: const Text('Confirm cancel'),
            ),
          ],
        ),
      );
      if (entered == null) return;
      _timer?.cancel();
      if (entered == duressPin) {
        // Duress PIN: show cancelled on screen, silently send SOS
        await _dispatchSos(triggeredBy: 'quiet', silentUi: true);
      }
      if (mounted) {
        setState(() => _cancelled = true);
      }
      return;
    }

    _timer?.cancel();
    if (mounted) context.pop();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pinCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final trip = ref.watch(activeTripProvider);
    final contacts = List<Map<String, dynamic>>.from((trip?['contacts'] as List?) ?? []);

    return Scaffold(
      appBar: AppBar(title: const Text('SOS')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: _cancelled
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: AppTheme.cardDecoration(color: AppTokens.lightGreen),
                      child: const Text(
                        'SOS cancelled.',
                        style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: AppTokens.forest),
                      ),
                    ),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: () => context.pop(),
                      child: const Text('Done'),
                    ),
                  ],
                )
              : _sent
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Container(
                            padding: const EdgeInsets.all(20),
                            decoration: AppTheme.cardDecoration(
                              color: _isOffline ? AppTokens.butter : AppTokens.sosRed,
                            ),
                            child: Text(
                              _isOffline ? s.offlineSos : s.sosSent,
                              style: TextStyle(
                                fontSize: 22,
                                fontWeight: FontWeight.w700,
                                color: _isOffline ? AppTokens.deepBrown : Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (contacts.isNotEmpty) ...[
                          Text('Alerted contacts', style: Theme.of(context).textTheme.titleLarge),
                          const SizedBox(height: 8),
                          ...contacts.map((c) => ListTile(
                                leading: const Icon(LucideIcons.checkCircle, color: AppTokens.forest),
                                title: Text('${c['name']} (${c['role']})'),
                                subtitle: Text('Email: ${c['email']} | SMS: ${c['phone']}'),
                              )),
                        ],
                        const Spacer(),
                        ElevatedButton(
                          onPressed: () => context.pop(),
                          child: const Text('Back'),
                        ),
                      ],
                    )
                  : Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          liveRegion: true,
                          child: Container(
                            padding: const EdgeInsets.all(28),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppTokens.sosRed,
                              border: Border.all(color: AppTokens.deepBrown, width: 3),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              '$_secondsLeft',
                              style: const TextStyle(
                                fontSize: 56,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 24),
                        const Text(
                          'Sending SOS to your circle...',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 32),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size.fromHeight(64),
                            backgroundColor: AppTokens.butter,
                          ),
                          onPressed: _handleCancel,
                          icon: const Icon(LucideIcons.x),
                          label: Text(s.cancel, style: const TextStyle(fontSize: 22)),
                        ),
                      ],
                    ),
        ),
      ),
    );
  }
}
