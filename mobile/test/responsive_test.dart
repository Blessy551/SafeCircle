import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/features/auth/login_screen.dart';
import 'package:safecircle/core/widgets/app_shell.dart';
import 'package:safecircle/core/widgets/page_header.dart';
import 'package:safecircle/main.dart';
import 'package:safecircle/services/api/api_client.dart';

/// Canned server answers so every screen renders with realistic content.
class _FakeApi extends ApiClient {
  @override
  String? get accessToken => 'test';

  @override
  bool get isAuthenticated => true;

  @override
  Future<Map<String, dynamic>> request(String method, String path, {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    return switch (path) {
      '/circles' => {
          'circles': [
            {
              'id': 'c1',
              'name': 'Family and close friends from the hostel',
              'isOwner': true,
              'code': 'ABC234',
              'pendingInvites': 1,
              'members': [
                {'userId': 'me', 'name': 'Ananya Rao', 'isYou': true, 'isOwner': true},
                {'userId': 'u2', 'name': 'Rohan Venkataraman', 'isYou': false, 'isOwner': false},
                {'userId': 'u3', 'name': 'Meera Rao', 'isYou': false, 'isOwner': false},
              ],
              'emailOnly': [
                {'id': 'e1', 'name': 'Kiran Subramanian', 'relationship': 'Aunt'},
              ],
            },
          ],
        },
      '/circles/invites' => {
          'invites': [
            {'id': 'i1', 'circleId': 'c2', 'circleName': 'Night shift at the library', 'inviterName': 'Priyanka Venkatesh'},
          ],
        },
      '/contacts' => {
          'contacts': [
            {
              'userId': 'u2',
              'name': 'Rohan Venkataraman',
              'phone': '+910000000002',
              'circles': [
                {'id': 'c1', 'name': 'Family and close friends from the hostel'},
              ],
            },
          ],
        },
      '/family/status' => {
          'people': [
            {'userId': 'u2', 'name': 'Rohan Rao', 'trip': null},
          ],
        },
      '/notifications' => {'notifications': <Object>[], 'unread': 2},
      '/me/routes' => {'routes': <Object>[]},
      '/trips' => {'trips': <Object>[]},
      _ => <String, dynamic>{},
    };
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api) {
    state = const AuthState(
      loading: false,
      authenticated: true,
      user: {'name': 'Ananya Rao', 'email': 'ananya@example.com', 'shakeEnabled': false},
    );
  }
}

final _trip = {
  '_id': 't1',
  'status': 'active',
  'destination': {'lat': 12.97, 'lng': 77.59, 'label': 'Central library, north entrance'},
  'note': 'Taking the 7:10 bus, blue jacket',
  'expectedArrival': DateTime.now().add(const Duration(minutes: 25)).toUtc().toIso8601String(),
  'shareLinks': <Map<String, dynamic>>[],
  'contacts': <Map<String, dynamic>>[],
};

Future<void> _openApp(WidgetTester tester, Size size, {bool withTrip = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = _FakeApi();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith((ref) => _SignedIn(api)),
        if (withTrip) activeTripProvider.overrideWith((ref) => _trip),
      ],
      child: const SafeCircleApp(),
    ),
  );
  await _settle(tester);
}

/// Lets futures resolve without waiting on repeating animations or timers.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 6; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

/// Unmounts the app and runs past the location timeouts (Places 6 s, start trip 8 s).
Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 9));
}

Future<void> _visit(WidgetTester tester, String path) async {
  GoRouter.of(tester.element(find.byType(Navigator).first)).go(path);
  await _settle(tester);
}

void _expectNoOverflow(WidgetTester tester, String where) {
  final error = tester.takeException();
  final detail = error is FlutterError ? error.toStringDeep() : '$error';
  expect(error, isNull, reason: '$where: $detail');
}

const _phone = Size(375, 812);
const _tablet = Size(800, 1024);
const _desktop = Size(1366, 900);
const _pages = ['/home', '/start-trip', '/circle', '/places', '/settings'];

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final (name, size) in const [('phone', _phone), ('tablet', _tablet), ('desktop', _desktop)]) {
    testWidgets('no overflow on any main screen, $name ${size.width.toInt()}px', (tester) async {
      await _openApp(tester, size);
      for (final page in _pages) {
        await _visit(tester, page);
        _expectNoOverflow(tester, page);
      }
      await _close(tester);
    });

    testWidgets('no overflow during a trip, $name ${size.width.toInt()}px', (tester) async {
      await _openApp(tester, size, withTrip: true);
      for (final page in ['/home', '/live-trip']) {
        await _visit(tester, page);
        _expectNoOverflow(tester, page);
      }
      await _close(tester);
    });
  }

  testWidgets('no overflow on the other screens at 375px', (tester) async {
    await _openApp(tester, _phone);
    for (final page in ['/circle/c1', '/notifications', '/checkin', '/fake-call']) {
      await _visit(tester, page);
      _expectNoOverflow(tester, page);
    }
    await _close(tester);
  });

  testWidgets('no overflow on the sign-in screen at 375px', (tester) async {
    tester.view.physicalSize = _phone;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(theme: AppTheme.light(compact: true), home: const LoginScreen()),
      ),
    );
    await _settle(tester);
    _expectNoOverflow(tester, '/login');
  });

  testWidgets('phone: header with Settings and Alerts, bar with Home, Trip, Circles, Places and SOS', (tester) async {
    await _openApp(tester, _phone);
    expect(find.byType(AppShell), findsOneWidget);
    for (final tab in ['Home', 'Trip', 'Circles', 'Places']) {
      expect(find.bySemanticsLabel(tab), findsOneWidget, reason: tab);
    }
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(find.byType(NotificationBell), findsOneWidget);
    // SOS sits in the bar on every page.
    expect(find.bySemanticsLabel('Send SOS alert to your circle'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Trip'));
    await _settle(tester);
    expect(find.text('Where are you going?'), findsOneWidget);
    expect(find.bySemanticsLabel('Send SOS alert to your circle'), findsOneWidget);

    await tester.tap(find.byTooltip('Settings'));
    await _settle(tester);
    expect(find.text('Settings'), findsWidgets);
    await _close(tester);
  });

  testWidgets('desktop: top bar tabs, no bottom bar', (tester) async {
    await _openApp(tester, _desktop);
    for (final tab in ['Home', 'Trips', 'Circle', 'Places', 'Settings']) {
      expect(find.widgetWithText(TextButton, tab), findsOneWidget, reason: tab);
    }
    expect(find.bySemanticsLabel('Circles'), findsNothing);
    await _close(tester);
  });

  testWidgets('phone: live trip map spans the page and is a large share of the screen', (tester) async {
    await _openApp(tester, _phone, withTrip: true);
    await _visit(tester, '/live-trip');
    final map = tester.getRect(find.bySemanticsLabel(RegExp('Live trip map')));
    expect(map.width, _phone.width - 32);
    expect(map.height, greaterThanOrEqualTo(_phone.height * 0.4));
    await _close(tester);
  });

  testWidgets('phone: map has zoom and recenter buttons, and a drag stops auto-follow', (tester) async {
    await _openApp(tester, _phone, withTrip: true);
    await _visit(tester, '/live-trip');
    expect(find.text('Zoom in'), findsOneWidget);
    expect(find.text('Zoom out'), findsOneWidget);
    expect(find.text('Following you'), findsOneWidget);

    final map = find.bySemanticsLabel(RegExp('Live trip map'));
    await tester.ensureVisible(map);
    await _settle(tester);
    // From the left edge, clear of the map buttons, and sideways so the page's own
    // vertical scrolling does not take the drag.
    await tester.dragFrom(tester.getRect(map).centerLeft + const Offset(30, 0), const Offset(150, 0));
    await _settle(tester);
    expect(find.text('Recenter'), findsOneWidget);

    await tester.tap(find.text('Recenter'));
    await _settle(tester);
    expect(find.text('Following you'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('phone: every tap target is at least 48 x 48', (tester) async {
    await _openApp(tester, _phone);
    for (final page in _pages) {
      await _visit(tester, page);
      await expectLater(tester, meetsGuideline(androidTapTargetGuideline), reason: page);
    }
    await _close(tester);
  });
}
