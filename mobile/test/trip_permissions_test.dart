import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/features/settings/settings_screen.dart';
import 'package:safecircle/features/trip/trip_permission_flow.dart';
import 'package:safecircle/services/foreground/foreground_service.dart';
import 'package:safecircle/services/permissions/trip_permissions.dart';

const _fresh = PermissionSnapshot(
  locationServiceOn: true,
  location: LocationAccess.notAsked,
  notificationsGranted: false,
  notificationsOffered: false,
  batteryExempt: false,
  batteryOffered: false,
);

class _FakeGateway implements PermissionGateway {
  PermissionSnapshot snap;
  LocationAccess locationAnswer;
  final log = <String>[];

  _FakeGateway(this.snap, {this.locationAnswer = LocationAccess.granted});

  @override
  Future<PermissionSnapshot> snapshot() async => snap;
  @override
  Future<LocationAccess> requestLocation() async {
    log.add('requestLocation');
    return locationAnswer;
  }

  @override
  Future<bool> requestNotifications() async {
    log.add('requestNotifications');
    return true;
  }

  @override
  Future<bool> notificationsAllowed() async => snap.notificationsGranted;
  @override
  Future<void> openNotificationSettings() async => log.add('openNotificationSettings');
  @override
  Future<void> openBatterySettings() async => log.add('openBattery');
  @override
  Future<void> openAppSettings() async => log.add('openAppSettings');
  @override
  Future<void> openLocationSettings() async => log.add('openLocationSettings');
  @override
  Future<void> markNotificationsOffered() async => log.add('markNotifications');
  @override
  Future<void> markBatteryOffered() async => log.add('markBattery');
}

void main() {
  group('nextPermissionStep', () {
    test('location first, with our explanation before the system prompt', () {
      expect(nextPermissionStep(_fresh), PermissionStep.locationDisclosure);
    });

    test('phone location off comes before anything else', () {
      expect(nextPermissionStep(_fresh.copyWith(locationServiceOn: false)), PermissionStep.locationServiceOff);
    });

    test('refused in this run, or refused for good, blocks the trip', () {
      expect(
        nextPermissionStep(_fresh.copyWith(location: LocationAccess.denied, locationAskedThisRun: true)),
        PermissionStep.locationBlocked,
      );
      expect(nextPermissionStep(_fresh.copyWith(location: LocationAccess.deniedForever)), PermissionStep.locationBlocked);
    });

    test('denied on an earlier trip gets the explanation and one more ask', () {
      expect(nextPermissionStep(_fresh.copyWith(location: LocationAccess.denied)), PermissionStep.locationDisclosure);
    });

    test('after location: notifications, then battery, then done', () {
      final s = _fresh.copyWith(location: LocationAccess.granted);
      expect(nextPermissionStep(s), PermissionStep.notificationDisclosure);
      expect(nextPermissionStep(s.copyWith(notificationsOffered: true)), PermissionStep.batteryDisclosure);
      expect(
        nextPermissionStep(s.copyWith(notificationsOffered: true, batteryOffered: true)),
        PermissionStep.done,
      );
    });

    test('notifications and battery are offered once and never block', () {
      final s = _fresh.copyWith(location: LocationAccess.granted, notificationsOffered: true, batteryOffered: true);
      expect(nextPermissionStep(s), PermissionStep.done);
    });

    test('already granted steps are skipped', () {
      final s = _fresh.copyWith(location: LocationAccess.granted, notificationsGranted: true, batteryExempt: true);
      expect(nextPermissionStep(s), PermissionStep.done);
    });
  });

  group('runTripPermissionFlow', () {
    Future<bool> run(WidgetTester tester, _FakeGateway g, List<String> taps) async {
      await tester.binding.setSurfaceSize(const Size(800, 2000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      final result = runTripPermissionFlow(ctx, g);
      for (final label in taps) {
        await tester.pumpAndSettle();
        await tester.tap(find.text(label));
      }
      await tester.pumpAndSettle();
      return result;
    }

    testWidgets('first trip: explain and ask each step, then start', (tester) async {
      final g = _FakeGateway(_fresh);
      expect(await run(tester, g, ['Continue', 'Continue', 'Skip']), isTrue);
      expect(g.log, ['requestLocation', 'requestNotifications', 'markNotifications', 'markBattery']);
    });

    testWidgets('location refused: the trip does not start and settings are offered', (tester) async {
      final g = _FakeGateway(_fresh, locationAnswer: LocationAccess.denied);
      expect(await run(tester, g, ['Continue', 'Open app settings']), isFalse);
      expect(g.log, ['requestLocation', 'openAppSettings']);
    });

    testWidgets('"Not now" on the location explanation never shows the system prompt', (tester) async {
      final g = _FakeGateway(_fresh);
      expect(await run(tester, g, ['Not now']), isFalse);
      expect(g.log, isEmpty);
    });
  });

  group('offerNotificationsOnce', () {
    Future<void> offer(WidgetTester tester, _FakeGateway g, {bool mayShow = true, String? tap}) async {
      late BuildContext ctx;
      await tester.pumpWidget(MaterialApp(home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      })));
      final done = offerNotificationsOnce(ctx, g, mayShow: () => mayShow);
      await tester.pumpAndSettle();
      if (tap != null) {
        await tester.tap(find.text(tap));
        await tester.pumpAndSettle();
      }
      expect(find.text('Allow notifications'), findsNothing);
      await done;
    }

    testWidgets('someone who refused location is still asked, once', (tester) async {
      final g = _FakeGateway(_fresh.copyWith(location: LocationAccess.deniedForever));
      await offer(tester, g, tap: 'Continue');
      expect(g.log, ['requestNotifications', 'markNotifications']);
    });

    testWidgets('it can be skipped, without the system prompt, and counts as asked', (tester) async {
      final g = _FakeGateway(_fresh);
      await offer(tester, g, tap: 'Skip');
      expect(g.log, ['markNotifications']);
    });

    testWidgets('nobody is asked when they are on or were offered before', (tester) async {
      for (final snap in [_fresh.copyWith(notificationsGranted: true), _fresh.copyWith(notificationsOffered: true)]) {
        final g = _FakeGateway(snap);
        await offer(tester, g);
        expect(g.log, isEmpty);
      }
    });

    testWidgets('it waits for next time while an SOS, check-in or fake call is open', (tester) async {
      final g = _FakeGateway(_fresh);
      await offer(tester, g, mayShow: false);
      expect(g.log, isEmpty);
    });
  });

  testWidgets('Settings shows if notifications are on, again after a visit to the system settings', (tester) async {
    tester.view.physicalSize = const Size(900, 3200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final g = _FakeGateway(_fresh);
    await tester.pumpWidget(ProviderScope(
      overrides: [permissionGatewayProvider.overrideWithValue(g)],
      child: const MaterialApp(home: SettingsScreen()),
    ));
    await tester.pump();
    Finder row(String state) => find.descendant(of: find.widgetWithText(ListTile, 'Notifications'), matching: find.text(state));
    expect(row('Off'), findsOneWidget);
    await tester.tap(find.text('Notifications'));
    expect(g.log, ['openNotificationSettings']);

    g.snap = _fresh.copyWith(notificationsGranted: true);
    for (final state in [AppLifecycleState.inactive, AppLifecycleState.resumed]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
    expect(row('On'), findsOneWidget);
  });

  test('the trip notification names the destination', () {
    expect(ForegroundTripService.notificationText('Central library'),
        'Sharing your location on the way to Central library');
    expect(ForegroundTripService.notificationText('  '), 'Sharing your location on the way');
  });
}
