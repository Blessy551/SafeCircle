import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/features/settings/pin_setup_screen.dart';
import 'package:safecircle/main.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/permissions/trip_permissions.dart';

/// Server with a wrong-PIN rule: only 1357 (safe) and 2468 (duress) end a trip, with one answer.
class _FakeApi extends ApiClient {
  final calls = <(String, Map<String, dynamic>?)>[];

  @override
  String? get accessToken => 'test';

  @override
  bool get isAuthenticated => true;

  Iterable<Map<String, dynamic>?> sent(String call) => calls.where((c) => c.$1 == call).map((c) => c.$2);

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    calls.add(('$method $path', body));
    if (path == '/trips/t1/arrive' || path == '/me/sos/safe' || path == '/me/sos/cancel') {
      if (body?['pin'] != '1357' && body?['pin'] != '2468') {
        throw ApiException(403, 'INVALID_PIN', 'Incorrect PIN. 4 tries left.');
      }
      return {'trip': {..._trip, 'status': 'arrived'}};
    }
    if (path == '/trips/t1/sos') {
      return {'trip': {..._trip, 'status': 'sos'}};
    }
    if (path == '/trips/t1/sos/stop') {
      if (body?['pin'] != '1357' && body?['pin'] != '2468') {
        throw ApiException(403, 'INVALID_PIN', 'Incorrect PIN. 4 tries left.');
      }
      return {'trip': {..._trip, 'status': 'active'}};
    }
    if (path == '/me/sos') {
      return {'trip': {..._trip, 'status': 'sos', 'emergencySosId': 'e1'}};
    }
    if ((method == 'PUT' && path == '/me') || path == '/me/pin/reset') {
      return {
        'user': {'name': 'Ananya', 'hasSafePin': true, 'hasDuressPin': true},
      };
    }
    if (path.startsWith('/places/reverse')) {
      return {
        'place': {'name': 'Central library'},
      };
    }
    return switch (path) {
      '/circles' => {
          'circles': [
            {
              'id': 'c1',
              'name': 'Family',
              'code': 'ABC234',
              'isOwner': true,
              'members': [
                {'userId': 'u1', 'name': 'Me', 'isYou': true, 'isOwner': true},
                {'userId': 'u-mom', 'name': 'Mom', 'isYou': false, 'isOwner': false},
              ],
            },
          ],
        },
      '/family/status' => {'people': <Object>[]},
      '/notifications' => {'notifications': <Object>[], 'unread': 0},
      '/me/routes' => {'routes': <Object>[]},
      '/trips' when method == 'GET' => {'trips': <Object>[]},
      _ => <String, dynamic>{},
    };
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api, {required bool hasPin}) {
    state = AuthState(
      loading: false,
      authenticated: true,
      user: {'name': 'Ananya', 'email': 'a@example.com', 'hasSafePin': hasPin, 'hasDuressPin': hasPin},
    );
  }
}

final _trip = <String, dynamic>{
  '_id': 't1',
  'status': 'active',
  'isDemo': true, // Keeps the device's GPS out of the test.
  'destination': {'lat': 12.97, 'lng': 77.59, 'label': 'Central library'},
  'expectedArrival': DateTime.now().add(const Duration(minutes: 25)).toUtc().toIso8601String(),
  'shareLinks': <Map<String, dynamic>>[],
  'contacts': <Map<String, dynamic>>[],
};

Future<ProviderContainer> _open(WidgetTester tester, _FakeApi api, {bool hasPin = true, bool withTrip = false}) async {
  tester.view.physicalSize = const Size(1366, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith((ref) => _SignedIn(api, hasPin: hasPin)),
        // The Android permission flow has its own tests (trip_permissions_test.dart).
        permissionGatewayProvider.overrideWithValue(null),
        if (withTrip) activeTripProvider.overrideWith((ref) => _trip),
      ],
      child: const SafeCircleApp(),
    ),
  );
  await _settle(tester);
  return ProviderScope.containerOf(tester.element(find.byType(Navigator).first));
}

/// Long enough for page transitions and the 3 second location limit.
Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _visit(WidgetTester tester, String path) async {
  GoRouter.of(tester.element(find.byType(Navigator).first)).go(path);
  await _settle(tester);
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text).last);
  await _settle(tester);
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 9));
}

Finder _field(String label) => find.widgetWithText(TextFormField, label);

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  // No Android tracking service in a test.
  setUp(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('flutter_foreground_task/methods'), (_) async => false);
  });

  testWidgets('safety confirmation in Settings can be retried without a visible trip', (tester) async {
    final api = _FakeApi();
    await _open(tester, api);
    await _visit(tester, '/settings');
    await tester.ensureVisible(find.text("Confirm I'm safe"));
    await _tap(tester, "Confirm I'm safe");
    for (final pin in ['0000', '2468']) {
      await tester.enterText(find.byType(TextField), pin);
      await _tap(tester, "I'm safe");
    }
    expect(find.text('Confirm you are safe'), findsNothing);
    await tester.ensureVisible(find.text("Confirm I'm safe"));
    await _tap(tester, "Confirm I'm safe");
    await tester.enterText(find.byType(TextField), '1357');
    await _tap(tester, "I'm safe");
    expect(api.sent('POST /me/sos/safe').map((body) => body?['pin']), ['0000', '2468', '1357']);
    await _close(tester);
  });

  testWidgets('wrong cancel PIN keeps the same SOS pending and allows another attempt', (tester) async {
    final api = _FakeApi();
    await _open(tester, api);
    await _visit(tester, '/sos-countdown');
    await _tap(tester, 'Cancel');
    await tester.enterText(find.byType(TextField), '0000');
    await _tap(tester, 'Cancel SOS');
    expect(find.textContaining('Incorrect PIN'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
    await tester.enterText(find.byType(TextField), '1357');
    await _tap(tester, 'Cancel SOS');
    final requests = api.sent('POST /me/sos/cancel');
    expect(requests.map((body) => body?['pin']), ['0000', '1357']);
    expect(requests.map((body) => body?['sosId']).toSet(), hasLength(1));
    expect(api.sent('POST /me/sos'), isEmpty);
    await _close(tester);
  });

  testWidgets('a sent standalone SOS can be ended directly without opening a trip page', (tester) async {
    final api = _FakeApi();
    final container = await _open(tester, api);
    await _visit(tester, '/sos-countdown');
    await _settle(tester);
    await _settle(tester);
    expect(find.text('Home, keep SOS active'), findsOneWidget);
    await _tap(tester, "I'm safe");
    await tester.enterText(find.byType(TextField), '0000');
    await _tap(tester, 'End SOS');
    expect(container.read(activeTripProvider)?['status'], 'sos');
    expect(find.textContaining('Incorrect PIN'), findsOneWidget);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, isEmpty);
    await tester.enterText(find.byType(TextField), '1357');
    await _tap(tester, 'End SOS');
    expect(container.read(activeTripProvider), isNull);
    expect(api.sent('POST /trips/t1/arrive').map((body) => body?['pin']), ['0000', '1357']);
    expect(api.sent('POST /trips'), isEmpty);
    await _close(tester);
  });

  testWidgets('an SOS sent during a trip is stopped with the PIN, and the trip goes on', (tester) async {
    final api = _FakeApi();
    final container = await _open(tester, api, withTrip: true);
    await _visit(tester, '/sos-countdown');
    await _settle(tester);
    await _settle(tester);
    expect(api.sent('POST /trips/t1/sos'), hasLength(1));
    await _tap(tester, "I'm safe");
    expect(find.text('Enter your PIN to stop SOS'), findsOneWidget);
    expect(find.text('Enter your PIN to end the trip'), findsNothing);

    await tester.enterText(find.byType(TextField), '0000');
    await _tap(tester, 'Stop SOS');
    expect(find.textContaining('Incorrect PIN'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '1357');
    await _tap(tester, 'Stop SOS');

    final stops = api.sent('POST /trips/t1/sos/stop');
    expect(stops.map((body) => body?['pin']), ['0000', '1357']);
    expect(stops.map((body) => body?['stopId']).toSet(), hasLength(1));
    expect(api.sent('POST /trips/t1/arrive'), isEmpty);
    expect(container.read(activeTripProvider)?['_id'], 't1');
    expect(container.read(activeTripProvider)?['status'], 'active');
    await _close(tester);
  });

  testWidgets('the live trip asks to stop the SOS while one is active, and keeps the trip', (tester) async {
    final api = _FakeApi();
    final container = await _open(tester, api);
    container.read(activeTripProvider.notifier).state = {..._trip, 'status': 'sos'};
    await _visit(tester, '/live-trip');
    await _tap(tester, "I'm safe, stop SOS");
    expect(find.text('Enter your PIN to stop SOS'), findsOneWidget);
    await _tap(tester, 'Keep SOS active');
    expect(container.read(activeTripProvider)?['status'], 'sos');

    await _tap(tester, "I'm safe, stop SOS");
    await tester.enterText(find.byType(TextField), '2468');
    await _tap(tester, 'Stop SOS');
    expect(api.sent('POST /trips/t1/sos/stop').single?['pin'], '2468');
    expect(api.sent('POST /trips/t1/arrive'), isEmpty);
    expect(container.read(activeTripProvider)?['status'], 'active');
    expect(find.text("I've arrived"), findsOneWidget);
    await _close(tester);
  });

  testWidgets('standalone SOS hides the ETA and can be ended from home', (tester) async {
    final api = _FakeApi();
    final container = await _open(tester, api);
    container.read(activeTripProvider.notifier).state = {..._trip, 'status': 'sos', 'emergencySosId': 'e1'};
    await _visit(tester, '/home');
    expect(find.textContaining('Arrive by'), findsNothing);
    expect(find.text('Central library'), findsNothing);
    await _tap(tester, "I'm safe");
    await tester.enterText(find.byType(TextField), '1357');
    await _tap(tester, 'End SOS');
    expect(container.read(activeTripProvider), isNull);
    expect(api.sent('POST /trips/t1/arrive'), hasLength(1));
    await _close(tester);
  });

  testWidgets('a wrong PIN keeps the trip, and both PINs end it on the same screen', (tester) async {
    final screens = <List<String?>>[];
    for (final pin in ['1357', '2468']) {
      final api = _FakeApi();
      final container = await _open(tester, api, withTrip: true);
      await _visit(tester, '/live-trip');
      await _tap(tester, "I've arrived");
      expect(find.text('Enter your PIN to end the trip'), findsOneWidget);
      expect(api.sent('POST /trips/t1/arrive'), isEmpty);

      await tester.enterText(find.byType(TextField), '0000');
      await _tap(tester, 'End trip');
      expect(find.text('Incorrect PIN. 4 tries left.'), findsOneWidget);
      expect(container.read(activeTripProvider), isNotNull);

      await tester.enterText(find.byType(TextField), pin);
      await _tap(tester, 'End trip');
      expect(container.read(activeTripProvider), isNull);
      expect(api.sent('POST /trips/t1/arrive').last, {'pin': pin});
      screens.add(tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).toList());
      await _close(tester);
    }
    expect(screens[0], screens[1]);
  });

  testWidgets('"I\'m safe" in the check-in asks for the PIN; backing out returns to the question', (tester) async {
    final api = _FakeApi();
    final container = await _open(tester, api, withTrip: true);
    container.read(checkinDueProvider.notifier).state = true;
    await _settle(tester);

    await _tap(tester, "I'm safe");
    expect(find.text('Did you reach safely?'), findsNothing);
    await _tap(tester, 'Keep trip');
    expect(find.text('Did you reach safely?'), findsOneWidget);
    expect(container.read(activeTripProvider), isNotNull);

    await _tap(tester, "I'm safe");
    await tester.enterText(find.byType(TextField), '1357');
    await _tap(tester, 'End trip');
    expect(container.read(activeTripProvider), isNull);
    expect(find.text('Did you reach safely?'), findsNothing);
    await _close(tester);
  });

  testWidgets('starting a trip explains and sets the PINs, then returns with the form filled in', (tester) async {
    final api = _FakeApi();
    await _open(tester, api, hasPin: false);
    await _visit(tester, '/start-trip');
    await tester.tap(find.byType(FlutterMap));
    await _settle(tester);
    await _tap(tester, 'Trip note');
    await tester.enterText(find.byType(TextFormField).last, 'Blue jacket');
    await _tap(tester, 'Arrive by');
    await _tap(tester, '1 hour');

    final start = find.widgetWithText(FilledButton, 'Start trip');
    await tester.tap(start);
    await _settle(tester);
    expect(
      find.text('Only you can start and end a trip or cancel an SOS. Your circle can trust that it was you.'),
      findsOneWidget,
    );
    expect(
      find.text('If someone forces you to end a trip or cancel an SOS, enter this instead. '
          'It will look normal, but your circle gets a silent alert.'),
      findsOneWidget,
    );
    await _tap(tester, 'Choose my PINs');

    await tester.enterText(_field('Safe PIN (4 to 6 digits)'), '1357');
    await tester.enterText(_field('Type it again'), '1358');
    await _tap(tester, 'Continue');
    expect(find.text('The PINs do not match.'), findsOneWidget);
    await tester.enterText(_field('Type it again'), '1357');
    await _tap(tester, 'Continue');

    await tester.enterText(_field('Duress PIN (4 to 6 digits)'), '1357');
    await tester.enterText(_field('Type it again'), '1357');
    await _tap(tester, 'Save my PINs');
    expect(find.text('This must be different from your safe PIN.'), findsOneWidget);
    expect(api.sent('PUT /me'), isEmpty);
    await tester.enterText(_field('Duress PIN (4 to 6 digits)'), '2468');
    await tester.enterText(_field('Type it again'), '2468');
    await tester.tap(find.text('Save my PINs'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    expect(api.sent('PUT /me').single, {'safePin': '1357', 'duressPin': '2468'});
    expect(find.byType(PinSetupScreen), findsNothing);
    expect(find.text('PINs saved. Check your trip, then start it.'), findsOneWidget);
    expect(find.text('Blue jacket'), findsOneWidget);
    await _settle(tester);

    // The trip goes out with what was typed before the setup, and nothing is asked again.
    expect(api.sent('POST /trips'), isEmpty);
    await tester.tap(start);
    await tester.pump();
    final trip = api.sent('POST /trips').single!;
    expect((trip['destination'] as Map)['label'], 'Central library');
    expect(trip['note'], 'Blue jacket');
    final minutes = DateTime.parse(trip['expectedArrival'] as String).difference(DateTime.now()).inMinutes;
    expect(minutes, inInclusiveRange(58, 60));
    await _close(tester);
  });

  testWidgets('settings change a PIN only with the current safe PIN', (tester) async {
    final api = _FakeApi();
    await _open(tester, api);
    await _visit(tester, '/settings');
    expect(find.text('Safe PIN'), findsOneWidget);
    expect(find.text('Duress PIN'), findsOneWidget);
    await _tap(tester, 'Change'); // The last one is the duress PIN.

    await tester.enterText(_field('New duress PIN (4 to 6 digits)'), '9753');
    await tester.enterText(_field('Type it again'), '9753');
    await _tap(tester, 'Save duress PIN');
    expect(api.sent('PUT /me'), isEmpty);
    await tester.enterText(_field('Current safe PIN'), '1357');
    await _tap(tester, 'Save duress PIN');
    expect(api.sent('PUT /me').single, {'duressPin': '9753', 'currentPin': '1357'});
    await _close(tester);
  });

  testWidgets('a forgotten safe PIN is replaced with the password and an emailed code', (tester) async {
    final api = _FakeApi();
    await _open(tester, api);
    await _visit(tester, '/settings');
    await _tap(tester, 'Forgot your safe PIN?');
    await tester.enterText(_field('Account password'), 'password123');
    await _tap(tester, 'Email me a code');
    expect(api.sent('POST /me/pin/forgot').single, {'password': 'password123'});

    await tester.enterText(_field('6-digit code'), '123456');
    await tester.enterText(_field('New safe PIN (4 to 6 digits)'), '9753');
    await tester.enterText(_field('Type it again'), '9753');
    await _tap(tester, 'Save safe PIN');
    expect(api.sent('POST /me/pin/reset').single, {'password': 'password123', 'code': '123456', 'safePin': '9753'});
    await _close(tester);
  });
}
