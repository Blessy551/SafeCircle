import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/features/fakecall/fake_call_scheduler.dart';
import 'package:safecircle/services/notifications/fake_call_notification.dart';

class _Notifier implements FakeCallNotifier {
  final shown = <String>[];
  var cancels = 0;
  @override
  Future<void> showRinging(String caller) async => shown.add(caller);
  @override
  Future<void> cancel() async => cancels++;
}

// testWidgets runs timers on fake time, so tester.pump(duration) moves the clock.
void main() {
  test('offers 1, 2, 5 and 10 minutes', () {
    expect(fakeCallDelays.map((d) => d.$1.inMinutes), [0, 1, 2, 5, 10]);
  });

  test('every voice has all its recorded lines bundled', () {
    for (final v in FakeCallVoice.values) {
      expect(v.clips, hasLength(6));
      for (final clip in v.clips) {
        expect(File('assets/$clip').existsSync(), isTrue, reason: clip);
      }
    }
  });

  testWidgets('a scheduled call rings once when due, and is taken once', (tester) async {
    final s = FakeCallScheduler(now: () => DateTime(2026, 12, 11, 20));
    s.schedule(const Duration(minutes: 2), 'Mom');
    expect(s.state.dueAt, DateTime(2026, 12, 11, 20, 2));
    await tester.pump(const Duration(minutes: 1, seconds: 59));
    expect(s.state.ringPending, isFalse);
    await tester.pump(const Duration(seconds: 1));
    expect(s.state.ringPending, isTrue);
    expect(s.state.ringCount, 1);
    expect(s.takeRing(), 'Mom');
    expect(s.takeRing(), isNull);
    expect(s.state.dueAt, isNull);
  });

  testWidgets('rings as a notification only while the app is off screen', (tester) async {
    final n = _Notifier();
    var background = true;
    final s = FakeCallScheduler(notifier: n, inBackground: () => background);
    s.schedule(const Duration(minutes: 1), 'Mom');
    await tester.pump(const Duration(minutes: 1));
    expect(n.shown, ['Mom']);
    s.takeRing();
    s.clearNotification();
    expect(n.cancels, 1);

    background = false;
    s.schedule(const Duration(minutes: 1), 'Dad');
    await tester.pump(const Duration(minutes: 1));
    expect(n.shown, ['Mom'], reason: 'on screen the ringing screen is enough');

    s.schedule(const Duration(minutes: 1), 'Dad');
    s.cancel();
    expect(n.cancels, 2);
  });

  test('the notification reads like a call', () {
    expect(fakeCallNotificationTitle('Mom'), 'Mom');
    expect(fakeCallNotificationTitle(''), 'Incoming call');
  });

  testWidgets('cancel stops the call', (tester) async {
    final s = FakeCallScheduler();
    s.schedule(const Duration(minutes: 1), 'Mom');
    s.cancel();
    await tester.pump(const Duration(minutes: 5));
    expect(s.state.ringPending, isFalse);
    expect(s.state.dueAt, isNull);
  });

  testWidgets('scheduling again replaces the earlier call', (tester) async {
    final s = FakeCallScheduler();
    s.schedule(const Duration(minutes: 1), 'Mom');
    s.schedule(const Duration(minutes: 5), 'Dad');
    await tester.pump(const Duration(minutes: 2));
    expect(s.state.ringPending, isFalse);
    await tester.pump(const Duration(minutes: 3));
    expect(s.takeRing(), 'Dad');
    expect(s.state.ringCount, 1);
  });

  test('countdown text', () {
    expect(fakeCallCountdownText(const Duration(seconds: 45)), '45 seconds');
    expect(fakeCallCountdownText(const Duration(minutes: 4, seconds: 30)), '4 min 30 s');
    expect(fakeCallCountdownText(const Duration(minutes: 2)), '2 min');
    expect(fakeCallCountdownText(const Duration(seconds: -3)), '0 seconds');
  });
}
