import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/outbox/outbox_service.dart';

class CheckinScreen extends ConsumerStatefulWidget {
  const CheckinScreen({super.key});

  @override
  ConsumerState<CheckinScreen> createState() => _CheckinScreenState();
}

class _CheckinScreenState extends ConsumerState<CheckinScreen> {
  int _secondsLeft = 120;
  Timer? _timer;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      if (_secondsLeft <= 0) {
        t.cancel();
      } else {
        setState(() => _secondsLeft--);
      }
    });
  }

  Future<void> _answer(String answer) async {
    final trip = ref.read(activeTripProvider);
    if (trip == null) {
      context.pop();
      return;
    }
    setState(() => _sending = true);
    try {
      await ref.read(outboxServiceProvider).enqueue(
            OutboxEntry(
              id: const Uuid().v4(),
              type: 'checkin',
              payload: {
                'tripId': trip['_id'],
                'answer': answer,
              },
              createdAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
      ref.read(checkinDueProvider.notifier).state = false;
      if (!mounted) return;
      if (answer == 'safe') {
        ref.read(activeTripProvider.notifier).state = null;
        context.go('/home');
      } else if (answer == 'help') {
        context.go('/sos-countdown');
      } else {
        context.pop();
      }
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Safety check-in')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.all(20),
                  decoration: AppTheme.cardDecoration(color: AppTokens.butter),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.checkinPrompt,
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 10),
                      Text('Time left: $_secondsLeft seconds', style: const TextStyle(fontSize: 18)),
                      const SizedBox(height: 8),
                      LinearProgressIndicator(
                        value: _secondsLeft / 120,
                        minHeight: 10,
                        color: AppTokens.deepBrown,
                        backgroundColor: AppTokens.sand,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 24),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.lightGreen,
                  foregroundColor: AppTokens.forest,
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: _sending ? null : () => _answer('safe'),
                child: Text(s.checkinYes),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(56)),
                onPressed: _sending ? null : () => _answer('not_yet'),
                child: Text(s.checkinNotYet),
              ),
              const SizedBox(height: 12),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppTokens.sosRed,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(56),
                ),
                onPressed: _sending ? null : () => _answer('help'),
                child: Text(s.checkinHelp),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
