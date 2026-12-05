import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../services/haptics/haptics.dart';
import '../../services/web/web_bridge.dart';
import '../providers/app_providers.dart';
import '../providers/family_providers.dart';
import '../theme/app_theme.dart';

/// App-wide trip helpers: screen wake lock during a trip, web shake detection,
/// resend on page return, and the in-page check-in banner.
class TripRuntime extends ConsumerStatefulWidget {
  final GoRouter router;
  final Widget child;

  const TripRuntime({super.key, required this.router, required this.child});

  @override
  ConsumerState<TripRuntime> createState() => _TripRuntimeState();
}

class _TripRuntimeState extends ConsumerState<TripRuntime> {
  bool _shakeRunning = false;
  bool _restoring = false;
  Map<String, dynamic>? _notice;

  static const _openStatuses = {'active', 'checkin_due', 'alert', 'sos'};

  /// GPS follows the active trip: on while a trip is open, off when it ends.
  void _syncTracking(Map<String, dynamic>? trip) {
    final svc = ref.read(locationBatchServiceProvider);
    final id = trip?['_id'] as String?;
    if (id == null) {
      if (svc.activeTripId != null) svc.stopTracking();
    } else if (svc.activeTripId != id) {
      unawaited(svc.startTracking(id));
    }
  }

  /// After a reload or a new sign-in the app forgets the trip; ask the server for an open one.
  Future<void> _restoreActiveTrip() async {
    if (_restoring || ref.read(activeTripProvider) != null) return;
    if (!ref.read(authProvider).authenticated) return;
    _restoring = true;
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/trips');
      final trips = List<Map<String, dynamic>>.from((res['trips'] as List?) ?? []);
      final open = trips.where((t) => _openStatuses.contains(t['status'])).toList();
      if (open.isNotEmpty && mounted && ref.read(activeTripProvider) == null) {
        ref.read(activeTripProvider.notifier).state = {
          ...open.first,
          'shareLinks': <Map<String, dynamic>>[],
          'contacts': <Map<String, dynamic>>[],
        };
      }
    } catch (_) {
      // Offline or signed out; nothing to restore.
    } finally {
      _restoring = false;
    }
  }

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      WebBridge.onPageVisible(_onPageVisible);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncTracking(ref.read(activeTripProvider));
      unawaited(_restoreActiveTrip());
    });
  }

  void _onPageVisible() {
    // Browsers drop the wake lock when the tab is hidden; take it again.
    if (ref.read(activeTripProvider) != null) {
      unawaited(WakelockPlus.enable().catchError((_) {}));
    }
    unawaited(() async {
      await ref.read(locationBatchServiceProvider).sendNow();
      await ref.read(outboxServiceProvider).flush();
    }());
  }

  void _syncWakelock(bool tripActive) {
    final f = tripActive ? WakelockPlus.enable() : WakelockPlus.disable();
    unawaited(f.catchError((_) {}));
  }

  void _syncShake() {
    if (!kIsWeb) return;
    final user = ref.read(authProvider).user;
    final enabled = (user?['shakeEnabled'] as bool?) ?? true;
    final allowed = ref.read(motionPermissionProvider);
    final threshold = ref.read(shakeSensitivityProvider);
    final shake = ref.read(shakeServiceProvider);

    if (enabled && allowed) {
      shake.start(
        thresholdG: threshold,
        onShakeDetected: () => widget.router.push('/sos-countdown'),
      );
      _shakeRunning = true;
    } else if (_shakeRunning) {
      shake.stop();
      _shakeRunning = false;
    }
  }

  @override
  void dispose() {
    ref.read(shakeServiceProvider).stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<Map<String, dynamic>?>(activeTripProvider, (prev, next) {
      if ((prev != null) != (next != null)) _syncWakelock(next != null);
      _syncTracking(next);
      if (next == null) ref.read(checkinDueProvider.notifier).state = false;
    });
    ref.listen<bool>(checkinDueProvider, (prev, next) {
      if (next && prev != true) {
        if (kIsWeb) WebBridge.playAlertTone();
        Haptics.vibrate(600);
      }
    });
    ref.listen<AuthState>(authProvider, (prev, next) {
      _syncShake();
      if (next.authenticated && prev?.authenticated != true) unawaited(_restoreActiveTrip());
      if (!next.authenticated) ref.read(activeTripProvider.notifier).state = null;
    });
    ref.listen<NotificationsState>(notificationsProvider, (_, next) {
      if (next.fresh.isEmpty) return;
      final urgent = next.fresh.firstWhere(
        (n) => n['kind'] == 'sos' || n['kind'] == 'missed_checkin',
        orElse: () => next.fresh.first,
      );
      if (urgent['kind'] == 'sos' || urgent['kind'] == 'missed_checkin') {
        if (kIsWeb) WebBridge.playAlertTone();
        Haptics.vibrate(800);
      }
      setState(() => _notice = urgent);
    });
    ref.listen(motionPermissionProvider, (_, __) => _syncShake());
    ref.listen(shakeSensitivityProvider, (_, __) => _syncShake());
    if (!_shakeRunning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_shakeRunning) _syncShake();
      });
    }

    final checkinDue = ref.watch(checkinDueProvider);
    final notice = _notice;
    if (!checkinDue && notice == null) return widget.child;

    return Column(
      children: [
        if (checkinDue) _CheckinBanner(onAnswer: () => widget.router.push('/checkin')),
        if (notice != null)
          _FamilyNoticeBanner(
            notice: notice,
            removeTopPadding: checkinDue,
            onView: () {
              setState(() => _notice = null);
              widget.router.push('/family/person/${notice['fromUserId']}');
            },
            onClose: () => setState(() => _notice = null),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: widget.child,
          ),
        ),
      ],
    );
  }
}

class _CheckinBanner extends ConsumerWidget {
  final VoidCallback onAnswer;

  const _CheckinBanner({required this.onAnswer});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(stringsProvider);
    return Material(
      color: AppTokens.accentSoft,
      child: SafeArea(
        bottom: false,
        child: Semantics(
          liveRegion: true,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTokens.line, width: 1.5)),
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.bellRing, color: AppTokens.ink),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Check-in due. ${s.checkinPrompt}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppTokens.ink,
                        ),
                      ),
                    ),
                  ],
                ),
                ElevatedButton(
                  onPressed: onAnswer,
                  child: const Text('Answer check-in'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}


/// A family member started a trip, pressed SOS, missed a check-in or arrived.
class _FamilyNoticeBanner extends StatelessWidget {
  final Map<String, dynamic> notice;
  final bool removeTopPadding;
  final VoidCallback onView;
  final VoidCallback onClose;

  const _FamilyNoticeBanner({
    required this.notice,
    required this.removeTopPadding,
    required this.onView,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final sos = notice['kind'] == 'sos';
    final icon = switch (notice['kind']) {
      'sos' => LucideIcons.siren,
      'missed_checkin' => LucideIcons.bellRing,
      'arrived' => LucideIcons.badgeCheck,
      _ => LucideIcons.navigation,
    };
    return Material(
      color: sos ? AppTokens.sosRed : AppTokens.navy,
      child: SafeArea(
        top: !removeTopPadding,
        bottom: false,
        child: Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
            child: Row(
              children: [
                Icon(icon, color: sos ? Colors.white : AppTokens.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    notice['text'] as String? ?? '',
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
                TextButton(
                  onPressed: onView,
                  child: Text(
                    'View',
                    style: TextStyle(
                      color: sos ? Colors.white : AppTokens.accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onClose,
                  child: const Text(
                    'Close',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
