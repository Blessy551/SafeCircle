import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/time/ist.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/providers/app_providers.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import 'trip_actions.dart';

const tripSteps = ['Started', 'En route', 'Check-in', 'Arrived'];

/// Which timeline step a server trip status is on.
int tripStepFor(String? status) => switch (status) {
      'checkin_due' || 'alert' => 2,
      'arrived' => 3,
      _ => 1,
    };

/// Status in words, per the UI spec labels.
String tripStatusText(String? status) => switch (status) {
      'checkin_due' => 'Check-in due',
      'alert' => 'Check-in missed',
      'sos' => 'SOS active',
      'arrived' => 'Arrived safe',
      'cancelled' => 'Cancelled',
      _ => 'On trip',
    };

/// "12:05 left" style countdown text, or how long ago the arrival time passed.
String etaCountdownText(Duration left) {
  if (left.isNegative || left == Duration.zero) {
    final over = -left.inMinutes;
    return over < 1 ? 'Arrival time is now' : 'Arrival time passed $over min ago';
  }
  final h = left.inHours;
  final m = left.inMinutes.remainder(60);
  final s = left.inSeconds.remainder(60);
  if (h > 0) return '$h h ${m.toString().padLeft(2, '0')} min left';
  return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')} left';
}

/// Active trip at a glance: status in words, destination, note, ETA countdown,
/// progress timeline and a large "I've arrived" button.
class TripStatusCard extends ConsumerStatefulWidget {
  final Map<String, dynamic> trip;
  final String? status;
  final String arrivedLabel;
  final Future<void> Function() onArrived;
  final VoidCallback? onOpen;

  /// The live trip on a phone: the time left large, a progress bar instead of the timeline.
  final bool compact;

  const TripStatusCard({
    super.key,
    required this.trip,
    required this.onArrived,
    required this.arrivedLabel,
    this.status,
    this.onOpen,
    this.compact = false,
  });

  @override
  ConsumerState<TripStatusCard> createState() => _TripStatusCardState();
}

class _TripStatusCardState extends ConsumerState<TripStatusCard> {
  Timer? _tick;
  bool _arriving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  Future<void> _arrive() async {
    setState(() {
      _arriving = true;
      _error = null;
    });
    try {
      await widget.onArrived();
    } catch (_) {
      if (mounted) {
        setState(() => _error = _sosOnTrip
            ? 'Could not stop the SOS. Check your connection and try again.'
            : 'Could not end the trip. Check your connection and try again.');
      }
    } finally {
      if (mounted) setState(() => _arriving = false);
    }
  }

  String? get _status => widget.status ?? widget.trip['status'] as String?;
  bool get _sosOnTrip => isSosOnTrip(widget.trip, _status);

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final emergency = widget.trip['emergencySosId'] != null;
    final status = _status;
    final dest = (widget.trip['destination'] as Map?)?['label'] as String? ?? 'No destination set';
    final note = (widget.trip['note'] as String?)?.trim();
    final eta = emergency ? null : DateTime.tryParse((widget.trip['expectedArrival'] as String?) ?? '')?.toLocal();
    final left = eta?.difference(DateTime.now());
    final late = left != null && left.isNegative;
    final started = DateTime.tryParse((widget.trip['createdAt'] as String?) ?? '')?.toLocal();
    final progress = started != null && eta != null && eta.isAfter(started)
        ? (DateTime.now().difference(started).inSeconds / eta.difference(started).inSeconds).clamp(0.05, 1.0)
        : null;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _StatusPill(status: status),
              if (!emergency)
                Text(
                  eta == null ? 'No arrival time' : 'Arrive by ${formatIst(eta)}',
                  style: t.bodyMedium?.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                ),
            ],
          ),
          if (!emergency) ...[
            const SizedBox(height: 16),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 3),
                  child: Icon(LucideIcons.mapPin, color: AppTokens.navy, size: 22),
                ),
                const SizedBox(width: 8),
                Expanded(child: Text(dest, style: t.headlineMedium?.copyWith(fontSize: 24))),
              ],
            ),
          ],
          if (note != null && note.isNotEmpty) ...[
            const SizedBox(height: 6),
            Padding(
              padding: const EdgeInsets.only(left: 30),
              child: Text(note, style: t.bodyMedium?.copyWith(fontSize: 15)),
            ),
          ],
          if (left != null && widget.compact) ...[
            const SizedBox(height: 12),
            Semantics(
              liveRegion: late,
              child: Text(
                etaCountdownText(left),
                style: AppFonts.display(const TextStyle(
                  fontSize: 34,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: AppTokens.ink,
                  fontFeatures: [FontFeature.tabularFigures()],
                )),
              ),
            ),
            if (progress != null) ...[
              const SizedBox(height: 10),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(
                  value: progress,
                  minHeight: 8,
                  color: AppTokens.accent,
                  backgroundColor: AppTokens.accentSoft,
                ),
              ),
            ],
          ] else if (left != null) ...[
            const SizedBox(height: 16),
            Semantics(
              liveRegion: late,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: late ? AppTokens.accentSoft : AppTokens.background,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(late ? LucideIcons.clockAlert : LucideIcons.clock, color: AppTokens.navy),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        etaCountdownText(left),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppTokens.ink,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
          if (!emergency && !widget.compact) ...[
            const SizedBox(height: 20),
            TripTimeline(step: tripStepFor(status)),
          ],
          const SizedBox(height: 20),
          ElevatedButton.icon(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppTokens.safeGreen,
              foregroundColor: Colors.white,
              minimumSize: const Size.fromHeight(60),
              textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
            ),
            onPressed: _arriving ? null : _arrive,
            icon: _arriving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                  )
                : const Icon(LucideIcons.circleCheck),
            label: Text(emergency
                ? (_arriving ? 'Ending SOS...' : "I'm safe")
                : _sosOnTrip
                    ? (_arriving ? 'Stopping SOS...' : "I'm safe, stop SOS")
                    : (_arriving ? 'Ending trip...' : widget.arrivedLabel)),
          ),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink)),
          ],
          if (widget.onOpen != null) ...[
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: widget.onOpen,
              icon: const Icon(LucideIcons.map),
              label: Text(emergency ? 'Open live map' : 'Open live trip'),
            ),
          ],
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  final String? status;

  const _StatusPill({required this.status});

  @override
  Widget build(BuildContext context) {
    final (Color bg, Color fg, IconData icon) = switch (status) {
      'sos' => (AppTokens.sosRed, Colors.white, LucideIcons.siren),
      'checkin_due' || 'alert' => (AppTokens.accentSoft, AppTokens.ink, LucideIcons.bellRing),
      'arrived' => (AppTokens.safeGreenSoft, AppTokens.ink, LucideIcons.badgeCheck),
      _ => (AppTokens.mint, AppTokens.navy, LucideIcons.navigation),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: fg),
          const SizedBox(width: 6),
          Text(tripStatusText(status), style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14, color: fg)),
        ],
      ),
    );
  }
}

/// Started -> En route -> Check-in -> Arrived, with the current step ringed.
class TripTimeline extends StatelessWidget {
  final int step;

  const TripTimeline({super.key, required this.step});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Trip progress: ${tripSteps[step]}, step ${step + 1} of ${tripSteps.length}',
      excludeSemantics: true,
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < tripSteps.length; i++) ...[
                if (i > 0)
                  Expanded(
                    child: Container(
                      height: 3,
                      color: i <= step ? AppTokens.navy : AppTokens.line,
                    ),
                  ),
                _Dot(state: i < step ? _DotState.done : (i == step ? _DotState.current : _DotState.upcoming)),
              ],
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < tripSteps.length; i++)
                Expanded(
                  child: Text(
                    tripSteps[i],
                    textAlign: switch (i) {
                      0 => TextAlign.left,
                      3 => TextAlign.right,
                      _ => TextAlign.center,
                    },
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: i == step ? FontWeight.w800 : FontWeight.w600,
                      color: i <= step ? AppTokens.ink : AppTokens.inkMuted,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

enum _DotState { done, current, upcoming }

class _Dot extends StatelessWidget {
  final _DotState state;

  const _Dot({required this.state});

  @override
  Widget build(BuildContext context) {
    return switch (state) {
      _DotState.done => Container(
          width: 22,
          height: 22,
          decoration: const BoxDecoration(color: AppTokens.navy, shape: BoxShape.circle),
          child: const Icon(LucideIcons.check, size: 14, color: Colors.white),
        ),
      _DotState.current => Container(
          width: 26,
          height: 26,
          decoration: BoxDecoration(
            color: AppTokens.surface,
            shape: BoxShape.circle,
            border: Border.all(color: AppTokens.accent, width: 6),
          ),
        ),
      _DotState.upcoming => Container(
          width: 18,
          height: 18,
          decoration: BoxDecoration(
            color: AppTokens.surface,
            shape: BoxShape.circle,
            border: Border.all(color: AppTokens.line, width: 3),
          ),
        ),
    };
  }
}
