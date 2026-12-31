import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/features/trip/start_trip_screen.dart';
import 'package:safecircle/features/trip/travel_mode.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/permissions/trip_permissions.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGps extends GeolocatorPlatform {
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async => Position(
        latitude: 12.97,
        longitude: 77.59,
        timestamp: DateTime.now(),
        accuracy: 10,
        altitude: 0,
        altitudeAccuracy: 0,
        heading: 0,
        headingAccuracy: 0,
        speed: 0,
        speedAccuracy: 0,
      );
}

/// 12.5 km away: 167 minutes on foot, 25 by car.
class _FakeApi extends ApiClient {
  final profiles = <String>[];
  final trips = <Map<String, dynamic>>[];
  bool routerDown = false;

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    if (path.startsWith('/places/route')) {
      final profile = Uri.parse(path).queryParameters['profile']!;
      profiles.add(profile);
      if (routerDown) throw ApiException(502, 'MAP_UNAVAILABLE', 'down');
      return {'distanceMeters': 12500, 'durationMinutes': profile == 'foot' ? 167 : 25, 'path': <Object>[]};
    }
    if (path.startsWith('/places/reverse')) {
      return {
        'place': {'name': 'Library'},
      };
    }
    if (path == '/trips') {
      trips.add(body!);
      throw ApiException(500, 'STOP', 'Enough for this test.');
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
                {'userId': 'u-meera', 'name': 'Meera', 'isYou': false, 'isOwner': false},
              ],
            },
          ],
        },
      _ => <String, dynamic>{},
    };
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api, String id) {
    state = AuthState(loading: false, authenticated: true, user: {'id': id, 'email': 'a@x.io', 'hasSafePin': true});
  }
}

/// Opens the form for [userId] and drops the pin.
Future<void> _open(WidgetTester tester, _FakeApi api, {String userId = 'u1'}) async {
  tester.view.physicalSize = const Size(1366, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(const SizedBox());
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith((ref) => _SignedIn(api, userId)),
        // The Android permission flow has its own tests (trip_permissions_test.dart).
        permissionGatewayProvider.overrideWithValue(null),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: const Scaffold(body: StartTripScreen())),
    ),
  );
  await _settle(tester);
  await tester.tap(find.byType(FlutterMap));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.tap(find.text(text));
  await _settle(tester);
}

/// Starts the trip and returns the minutes until the arrival time that was sent.
Future<int> _start(WidgetTester tester, _FakeApi api) async {
  await tester.tap(find.widgetWithText(FilledButton, 'Start trip'));
  await _settle(tester);
  return DateTime.parse(api.trips.last['expectedArrival'] as String).difference(DateTime.now()).inMinutes;
}

void main() {
  test('estimate text per mode', () {
    String text(TravelMode m, int meters, int minutes) => estimateText(m, meters: meters, routeMinutes: minutes);
    expect(text(TravelMode.walk, 850, 11), '850 m · about 11 min on foot');
    expect(text(TravelMode.twoWheeler, 12500, 35), '12.5 km · approx. 46 min by two-wheeler');
    expect(text(TravelMode.car, 12500, 40), '12.5 km · approx. 1 h by car');
    expect(text(TravelMode.bus, 12500, 35), '12.5 km · approx. 1 h 10 min by bus');
  });

  test('default mode is walk under 2 km, otherwise car', () {
    expect(defaultTravelMode(1999), TravelMode.walk);
    expect(defaultTravelMode(2000), TravelMode.car);
  });

  test('default arrival adds 10 minutes and rounds up to 5', () {
    expect(defaultArrival(DateTime(2026, 12, 10, 18, 2), 35), DateTime(2026, 12, 10, 18, 50));
    expect(defaultArrival(DateTime(2026, 12, 10, 18, 0), 35), DateTime(2026, 12, 10, 18, 45));
    expect(defaultArrival(DateTime(2026, 12, 10, 18, 0, 1), 35), DateTime(2026, 12, 10, 18, 50));
    expect(defaultArrival(DateTime(2026, 12, 10, 23, 50), 12), DateTime(2026, 12, 11, 0, 15));
  });

  group('start trip form', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
      GeolocatorPlatform.instance = _FakeGps();
    });

    testWidgets('picks a mode by distance, then follows and remembers the choice per user', (tester) async {
      final api = _FakeApi();
      await _open(tester, api);
      expect(find.text('12.5 km · approx. 38 min by car'), findsOneWidget);

      await _tap(tester, 'Bus');
      expect(find.text('12.5 km · approx. 50 min by bus'), findsOneWidget);
      // Car, two-wheeler and bus share one route, so the router is not asked again.
      expect(api.profiles, ['foot', 'car']);
      expect(await _start(tester, api), inInclusiveRange(59, 65));
      expect(api.trips.last['travelMode'], 'bus');
      expect(api.trips.last['circleIds'], ['c1']);

      await _open(tester, _FakeApi());
      expect(find.textContaining('by bus'), findsOneWidget);
      await _open(tester, _FakeApi(), userId: 'u2');
      expect(find.textContaining('by car'), findsOneWidget);
    });

    testWidgets('starts without a destination, with the arrival time optional', (tester) async {
      final api = _FakeApi();
      await _open(tester, api);
      await _tap(tester, 'Start without a destination');
      expect(find.text('Search destination'), findsNothing);
      expect(find.text('Arrive by (optional)'), findsOneWidget);
      expect(find.text('No arrival time'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Start trip'));
      await _settle(tester);
      expect(api.trips.last.keys, isNot(anyOf(contains('destination'), contains('expectedArrival'), contains('travelMode'))));
      expect(api.trips.last['circleIds'], ['c1']);

      // A time can still be set.
      final timed = _FakeApi();
      await _open(tester, timed);
      await _tap(tester, 'Start without a destination');
      await _tap(tester, 'Arrive by (optional)');
      await _tap(tester, '45 min');
      expect(await _start(tester, timed), inInclusiveRange(44, 45));
      expect(timed.trips.last.containsKey('destination'), isFalse);
    });

    testWidgets('going back to a destination asks for one again', (tester) async {
      final api = _FakeApi();
      await _open(tester, api);
      await _tap(tester, 'Start without a destination');
      await _tap(tester, 'Choose a destination instead');
      await tester.tap(find.widgetWithText(FilledButton, 'Start trip'));
      await _settle(tester);
      expect(api.trips, isEmpty);
      expect(find.text('Enter where you are going.'), findsOneWidget);
    });

    testWidgets('a time the user chose stays when the mode changes', (tester) async {
      final api = _FakeApi();
      await _open(tester, api);
      await _tap(tester, 'Arrive by');
      await _tap(tester, '45 min');
      await _tap(tester, 'Walk');
      expect(find.text('12.5 km · about 2 h 47 min on foot'), findsOneWidget);
      expect(await _start(tester, api), inInclusiveRange(44, 45));
    });

    testWidgets('without a route the form still works, with 30 minutes', (tester) async {
      final api = _FakeApi()..routerDown = true;
      await _open(tester, api);
      expect(find.text('No travel time found. Set your arrival time yourself.'), findsOneWidget);
      expect(await _start(tester, api), inInclusiveRange(29, 30));
      expect(api.trips.last.containsKey('travelMode'), isFalse);
    });
  });
}
