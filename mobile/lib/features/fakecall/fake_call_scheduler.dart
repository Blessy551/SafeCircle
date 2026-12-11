import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The delays the user can pick. 0 rings at once.
const fakeCallDelays = <(Duration, String)>[
  (Duration.zero, 'Now'),
  (Duration(minutes: 1), '1 min'),
  (Duration(minutes: 2), '2 min'),
  (Duration(minutes: 5), '5 min'),
  (Duration(minutes: 10), '10 min'),
];

class FakeCallState {
  /// When the call is due, while one is scheduled.
  final DateTime? dueAt;
  final String caller;

  /// Raised by one each time a scheduled call starts ringing, so listeners see every ring.
  final int ringCount;

  /// A ring that no fake-call screen has picked up yet.
  final bool ringPending;

  const FakeCallState({this.dueAt, this.caller = '', this.ringCount = 0, this.ringPending = false});
}

/// Keeps a scheduled fake call alive while the user leaves the fake-call screen. A plain Dart
/// timer: it fires while the process lives, that is while the app is open or a trip's foreground
/// service runs. No exact alarms and no full-screen intent (Play restricts both).
class FakeCallScheduler extends StateNotifier<FakeCallState> {
  final DateTime Function() _now;
  Timer? _timer;

  FakeCallScheduler({DateTime Function()? now})
      : _now = now ?? DateTime.now,
        super(const FakeCallState());

  void schedule(Duration delay, String caller) {
    _timer?.cancel();
    state = FakeCallState(dueAt: _now().add(delay), caller: caller, ringCount: state.ringCount);
    _timer = Timer(delay, _ring);
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
    state = FakeCallState(ringCount: state.ringCount);
  }

  // TODO(A7): when the app is not on screen, also show a heads-up notification on the
  // "safecircle_fake_call" channel (ringtone, vibration) that opens /fake-call. Needs
  // flutter_local_notifications, pending approval of that dependency.
  void _ring() {
    _timer = null;
    state = FakeCallState(caller: state.caller, ringCount: state.ringCount + 1, ringPending: true);
  }

  /// The fake-call screen took the ring. Returns the caller, or null if nothing was pending.
  String? takeRing() {
    if (!state.ringPending) return null;
    final caller = state.caller;
    state = FakeCallState(ringCount: state.ringCount);
    return caller;
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }
}

final fakeCallProvider = StateNotifierProvider<FakeCallScheduler, FakeCallState>((ref) => FakeCallScheduler());

/// "4 min 30 s" or "45 seconds".
String fakeCallCountdownText(Duration left) {
  final s = left.inSeconds < 0 ? 0 : left.inSeconds;
  if (s < 60) return '$s seconds';
  final rest = s % 60;
  return rest == 0 ? '${s ~/ 60} min' : '${s ~/ 60} min $rest s';
}
