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

  @override
  void initState() {
    super.initState();
    if (kIsWeb) {
      WebBridge.onPageVisible(_onPageVisible);
    }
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
      if (next == null) ref.read(checkinDueProvider.notifier).state = false;
    });
    ref.listen<bool>(checkinDueProvider, (prev, next) {
      if (next && prev != true) {
        if (kIsWeb) WebBridge.playAlertTone();
        Haptics.vibrate(600);
      }
    });
    ref.listen(authProvider, (_, __) => _syncShake());
    ref.listen(motionPermissionProvider, (_, __) => _syncShake());
    ref.listen(shakeSensitivityProvider, (_, __) => _syncShake());
    if (!_shakeRunning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_shakeRunning) _syncShake();
      });
    }

    final checkinDue = ref.watch(checkinDueProvider);
    if (!checkinDue) return widget.child;

    return Column(
      children: [
        _CheckinBanner(onAnswer: () => widget.router.push('/checkin')),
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
      color: AppTokens.butter,
      child: SafeArea(
        bottom: false,
        child: Semantics(
          liveRegion: true,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: AppTokens.deepBrown, width: 2)),
            ),
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 8,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(LucideIcons.bellRing, color: AppTokens.deepBrown),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Check-in due. ${s.checkinPrompt}',
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          color: AppTokens.deepBrown,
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
