import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons/lucide_icons.dart';
import 'package:uuid/uuid.dart';
import 'package:vibration/vibration.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/outbox/outbox_service.dart';

class FakeCallScreen extends ConsumerStatefulWidget {
  const FakeCallScreen({super.key});

  @override
  ConsumerState<FakeCallScreen> createState() => _FakeCallScreenState();
}

class _FakeCallScreenState extends ConsumerState<FakeCallScreen> {
  final _callerCtrl = TextEditingController(text: 'Mom');
  int _delaySeconds = 0;
  bool _ringing = false;
  bool _inCall = false;
  bool _quietSent = false;
  Timer? _delayTimer;

  void _startFakeCall() {
    _delayTimer?.cancel();
    if (_delaySeconds == 0) {
      _triggerRing();
    } else {
      _delayTimer = Timer(Duration(seconds: _delaySeconds), _triggerRing);
    }
  }

  void _triggerRing() {
    if (!mounted) return;
    Vibration.vibrate(duration: 800);
    setState(() {
      _ringing = true;
      _inCall = false;
    });
  }

  Future<void> _sendQuietSos() async {
    final trip = ref.read(activeTripProvider);
    if (trip != null) {
      await ref.read(outboxServiceProvider).enqueue(
            OutboxEntry(
              id: const Uuid().v4(),
              type: 'sos',
              payload: {
                'tripId': trip['_id'],
                'triggeredBy': 'quiet',
              },
              createdAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
    }
    if (mounted) {
      setState(() => _quietSent = true);
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _callerCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);

    if (_ringing || _inCall) {
      return Scaffold(
        backgroundColor: AppTokens.deepBrown,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Column(
                  children: [
                    const SizedBox(height: 40),
                    const Icon(LucideIcons.phoneCall, size: 56, color: AppTokens.butter),
                    const SizedBox(height: 16),
                    Text(
                      _callerCtrl.text.trim().isEmpty ? 'Caller' : _callerCtrl.text.trim(),
                      style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _inCall ? 'Call connected' : 'Incoming call...',
                      style: const TextStyle(fontSize: 18, color: AppTokens.butterLight),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!_inCall)
                      ElevatedButton(
                        style: ElevatedButton.styleFrom(backgroundColor: AppTokens.lightGreen),
                        onPressed: () => setState(() {
                          _ringing = false;
                          _inCall = true;
                        }),
                        child: const Text('Answer call'),
                      ),
                    const SizedBox(height: 12),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(backgroundColor: AppTokens.butter),
                      onPressed: () => setState(() {
                        _ringing = false;
                        _inCall = false;
                      }),
                      child: const Text('End call'),
                    ),
                    const SizedBox(height: 12),
                    OutlinedButton(
                      onPressed: _sendQuietSos,
                      child: Text(_quietSent ? 'Quiet SOS sent' : s.quietSos),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(title: Text(s.fakeCall)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: _callerCtrl,
                decoration: const InputDecoration(labelText: 'Caller name'),
              ),
              const SizedBox(height: 16),
              const Text('Delay', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final opt in const [
                    (0, 'Now'),
                    (10, '10 seconds'),
                    (30, '30 seconds'),
                    (60, '1 minute'),
                  ])
                    ChoiceChip(
                      label: Text(opt.$2),
                      selected: _delaySeconds == opt.$1,
                      selectedColor: AppTokens.lightGreen,
                      onSelected: (_) => setState(() => _delaySeconds = opt.$1),
                    ),
                ],
              ),
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: _startFakeCall,
                icon: const Icon(LucideIcons.phone),
                label: const Text('Start fake call'),
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _sendQuietSos,
                icon: const Icon(LucideIcons.shieldAlert),
                label: Text(_quietSent ? 'Quiet SOS queued' : s.quietSos),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => context.pop(),
                child: const Text('Close'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
