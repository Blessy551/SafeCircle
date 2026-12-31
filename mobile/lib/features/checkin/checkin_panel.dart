import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../services/outbox/outbox_service.dart';
import '../../services/trip_socket/trip_socket.dart';

/// The check-in question with its answers. "Safe" ends the trip, which needs the PIN, so the host
/// asks for it in [onSafe]. The other answers are queued through the outbox (idempotent by id).
/// [onAnswered] then tells the host which one was picked, so it decides where to go next.
class CheckinPanel extends ConsumerStatefulWidget {
  final void Function(String answer) onAnswered;
  final void Function(String id) onHelp;

  /// Asks for the PIN and ends the trip. False when the user backed out.
  final Future<bool> Function() onSafe;

  const CheckinPanel({super.key, required this.onAnswered, required this.onHelp, required this.onSafe});

  @override
  ConsumerState<CheckinPanel> createState() => _CheckinPanelState();
}

class _CheckinPanelState extends ConsumerState<CheckinPanel> {
  /// The usual time to answer. Trips at unusual hours get less.
  static const _defaultWindow = Duration(minutes: 2);

  late final Duration _window = switch (ref.read(activeTripProvider)?['checkinWindowMs']) {
    final num ms when ms > 0 => Duration(milliseconds: ms.round()),
    _ => _defaultWindow,
  };
  late DateTime _endsAt;
  Timer? _timer;
  String? _sending;
  String? _error;

  int get _secondsLeft {
    final left = (_endsAt.difference(DateTime.now()).inMilliseconds / 1000).ceil();
    return left.clamp(0, _window.inSeconds);
  }

  @override
  void initState() {
    super.initState();
    // The panel may open late or again. The server's own deadline wins once it is known.
    final known = ref.read(tripSocketProvider).checkinEndsAt;
    _endsAt = known != null && known.isAfter(DateTime.now()) ? known : DateTime.now().add(_window);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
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
      final id = const Uuid().v4();
      final onHelp = widget.onHelp;
      final due = ref.read(checkinDueProvider.notifier);
      final onAnswered = widget.onAnswered;
      // The position the trip already has: help must not wait for a new fix.
      final fix = ref.read(locationBatchServiceProvider).state.position;
      final fresh = fix != null && DateTime.now().difference(fix.timestamp).inMinutes < 2;
      await ref.read(outboxServiceProvider).enqueue(
            OutboxEntry(
              id: id,
              type: 'checkin',
              payload: {
                'tripId': trip['_id'],
                'answer': answer,
                if (fresh) 'location': {'lat': fix.latitude, 'lng': fix.longitude},
              },
              createdAt: DateTime.now().toUtc().toIso8601String(),
            ),
          );
      due.state = false;
      if (answer == 'help') {
        onHelp(id);
      } else {
        onAnswered(answer);
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Your answer could not be saved. Try again.');
    } finally {
      if (mounted) setState(() => _sending = null);
    }
  }

  String _formatRemaining(int sec) {
    final m = (sec ~/ 60).toString();
    final s = (sec % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final busy = _sending != null;
    final noMoreTime = ref.watch(extensionsUsedUpProvider);
    final trip = ref.watch(activeTripProvider);
    // Started without a destination, so there is no place to have reached.
    final roaming = trip != null && trip['destination'] == null;
    // Asked on the way after a long stop, so arriving is not the question.
    final stalled = ref.watch(tripSocketProvider.select((t) => t.checkinStalled));
    ref.listen(tripSocketProvider.select((t) => t.checkinEndsAt), (_, next) {
      if (next != null) setState(() => _endsAt = next);
    });

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Eyebrow('Check-in'),
              const SizedBox(height: 6),
              Text(
                roaming || stalled ? 'Are you safe?' : s.checkinPrompt,
                style: AppFonts.display(const TextStyle(
                  fontSize: 28,
                  height: 1.12,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.ink,
                )),
              ),
              const SizedBox(height: 8),
              Text(
                noMoreTime
                    ? 'You have already asked for more time twice. Confirm with your PIN to mark arrived, or ask for help.'
                    : roaming
                    ? 'Confirm with your PIN to end the trip, or let your circle know you are still out.'
                    : stalled
                    ? 'You have been in one place for a while. Confirm with your PIN to end the trip, or let your circle know you are still on the way.'
                    : 'Confirm with your PIN to mark arrived, or let your circle know you need more time.',
                style: AppFonts.body(const TextStyle(fontSize: 13.5, height: 1.4, color: AppTokens.inkMuted)),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: AppTokens.navy,
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      children: [
                        const Icon(LucideIcons.clock, size: 16, color: AppTokens.accent),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Time left to answer',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: Colors.white),
                          ),
                        ),
                        Text(
                          _formatRemaining(_secondsLeft),
                          style: AppFonts.heading(const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppTokens.accent,
                          )),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(99),
                      child: LinearProgressIndicator(
                        value: _secondsLeft / _window.inSeconds,
                        minHeight: 6,
                        color: AppTokens.accent,
                        backgroundColor: Colors.white.withValues(alpha: 0.2),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),
        _BigAnswer(
          label: s.checkinYes,
          icon: LucideIcons.circleCheck,
          background: AppTokens.navy,
          foreground: Colors.white,
          busy: _sending == 'safe',
          onPressed: busy ? null : () => _answer('safe'),
        ),
        if (!noMoreTime) ...[
          const SizedBox(height: 12),
          _BigAnswer(
            label: s.checkinNotYet,
            icon: LucideIcons.hourglass,
            background: AppTokens.accentSoft,
            foreground: AppTokens.ink,
            busy: _sending == 'not_yet',
            onPressed: busy ? null : () => _answer('not_yet'),
          ),
        ],
        const SizedBox(height: 16),
        // The modal blocks the bottom bar, so help must also be reachable here.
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
        minimumSize: const Size.fromHeight(60),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
      onPressed: onPressed,
      icon: busy
          ? SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: foreground))
          : Icon(icon, size: 26),
      label: Text(label),
    );
  }
}
