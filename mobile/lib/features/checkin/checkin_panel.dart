import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../services/outbox/outbox_service.dart';

/// The check-in question with its answers. "Safe" ends the trip, which needs the PIN, so the host
/// asks for it in [onSafe]. The other answers are queued through the outbox (idempotent by id).
/// [onAnswered] then tells the host which one was picked, so it decides where to go next.
class CheckinPanel extends ConsumerStatefulWidget {
  final void Function(String answer) onAnswered;

  /// Asks for the PIN and ends the trip. False when the user backed out.
  final Future<bool> Function() onSafe;

  const CheckinPanel({super.key, required this.onAnswered, required this.onSafe});

  @override
  ConsumerState<CheckinPanel> createState() => _CheckinPanelState();
}

class _CheckinPanelState extends ConsumerState<CheckinPanel> {
  static const _windowSeconds = 120;
  int _secondsLeft = _windowSeconds;
  Timer? _timer;
  String? _sending;
  String? _error;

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

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _answer(String answer) async {
    final trip = ref.read(activeTripProvider);
    if (trip == null) {
      widget.onAnswered(answer);
      return;
    }
    setState(() {
      _sending = answer;
      _error = null;
    });
    try {
      if (answer == 'safe') {
        // Ending the trip can remove this panel, so keep the callback.
        final onAnswered = widget.onAnswered;
        if (await widget.onSafe()) onAnswered(answer);
        return;
      }
      await ref.read(outboxServiceProvider).enqueue(
            OutboxEntry(
              id: const Uuid().v4(),
              type: 'checkin',
              payload: {'tripId': trip['_id'], 'answer': answer},
              createdAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
      ref.read(checkinDueProvider.notifier).state = false;
      widget.onAnswered(answer);
    } catch (_) {
      if (mounted) setState(() => _error = 'Your answer could not be saved. Try again.');
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final busy = _sending != null;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: const BoxDecoration(color: AppTokens.accentSoft, shape: BoxShape.circle),
                    child: const Icon(LucideIcons.bellRing, color: AppTokens.ink),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Text(
                      s.checkinPrompt,
                      style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: AppTokens.ink, height: 1.2),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Text(
                'Time left: $_secondsLeft seconds',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: AppTokens.ink),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: _secondsLeft / _windowSeconds,
                  minHeight: 10,
                  color: AppTokens.navy,
                  backgroundColor: AppTokens.mint,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 24),
        _BigAnswer(
          label: s.checkinYes,
          icon: LucideIcons.circleCheck,
          background: AppTokens.safeGreen,
          foreground: Colors.white,
          busy: _sending == 'safe',
          onPressed: busy ? null : () => _answer('safe'),
        ),
        const SizedBox(height: 12),
        _BigAnswer(
          label: s.checkinNotYet,
          icon: LucideIcons.hourglass,
          background: AppTokens.accent,
          foreground: AppTokens.ink,
          busy: _sending == 'not_yet',
          onPressed: busy ? null : () => _answer('not_yet'),
        ),
        const SizedBox(height: 16),
        TextButton.icon(
          style: TextButton.styleFrom(
            foregroundColor: AppTokens.sosRed,
            minimumSize: const Size.fromHeight(48),
            textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          onPressed: busy ? null : () => _answer('help'),
          icon: const Icon(LucideIcons.siren),
          label: Text(s.checkinHelp),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(_error!, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w700)),
        ],
      ],
    );
  }
}

class _BigAnswer extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color background;
  final Color foreground;
  final bool busy;
  final VoidCallback? onPressed;

  const _BigAnswer({
    required this.label,
    required this.icon,
    required this.background,
    required this.foreground,
    required this.busy,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        backgroundColor: background,
        foregroundColor: foreground,
        disabledBackgroundColor: background.withValues(alpha: 0.5),
        disabledForegroundColor: foreground,
        minimumSize: const Size.fromHeight(68),
        textStyle: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
      ),
      onPressed: onPressed,
      icon: busy
          ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: foreground))
          : Icon(icon, size: 26),
      label: Text(label),
    );
  }
}
