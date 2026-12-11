import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/features/fakecall/fake_call_scheduler.dart';

// testWidgets runs timers on fake time, so tester.pump(duration) moves the clock.
void main() {
  test('offers 1, 2, 5 and 10 minutes', () {
    expect(fakeCallDelays.map((d) => d.$1.inMinutes), [0, 1, 2, 5, 10]);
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
