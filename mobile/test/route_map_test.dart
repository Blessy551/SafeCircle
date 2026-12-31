import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:safecircle/core/widgets/route_map.dart';
import 'package:safecircle/services/foreground/foreground_service.dart';

void main() {
  RouteFix fix(double lat, int seconds, [double accuracy = 5]) => (
    point: LatLng(lat, 77),
    time: DateTime.utc(2026).add(Duration(seconds: seconds)),
    accuracy: accuracy,
  );

  test('draws separate paths across GPS jumps', () {
    final lines = routeSegments([fix(12, 0), fix(12.001, 5), fix(13, 10), fix(13.001, 15)]);
    expect(lines.map((l) => l.length), [2, 2]);
    expect(lines.last.first.latitude, 13);
  });

  test('never bridges gaps, poor accuracy, impossible speed or old fixes', () {
    for (final bad in [fix(12.001, 100), fix(12.001, 5, 200), fix(12.004, 1), fix(12.001, 0)]) {
      expect(routeSegments([fix(12, 0), bad]), isEmpty);
    }
    expect(routeSegments([fix(12, 0), fix(12, 1, 200), fix(12, 2)]), isEmpty);
  });

  test('does not draw GPS wobble while standing still', () {
    // About 20 to 60 m of scatter around one spot, each fix reporting 40 to 70 m accuracy.
    final wobble = [0.0, 0.0004, -0.0003, 0.0005, -0.0002, 0.0003, -0.0004, 0.0001];
    final lines = routeSegments([
      for (var i = 0; i < wobble.length; i++) fix(12 + wobble[i], i * 5, 40 + (i % 4) * 10),
    ]);
    expect(lines, isEmpty);
  });

  test('draws real movement through noisy fixes without zigzag', () {
    // Walking north about 1.4 m/s with 30 m accuracy: only every few fixes clears the noise.
    final lines = routeSegments([
      for (var i = 0; i < 20; i++) fix(12 + i * 0.0000622, i * 5, 30),
    ]);
    expect(lines, hasLength(1));
    final lats = lines.single.map((p) => p.latitude).toList();
    for (var i = 1; i < lats.length; i++) {
      expect(lats[i], greaterThan(lats[i - 1]));
    }
    expect(lats.length, lessThan(20));
  });

  test('small steps from precise fixes still draw', () {
    final lines = routeSegments([fix(12, 0), fix(12.00012, 5), fix(12.00024, 10)]);
    expect(lines.single, hasLength(3));
  });

  test('travel bearing follows the route, and the phone heading only while moving', () {
    final north = routeSegments([fix(12, 0), fix(12.001, 5)]);
    const me = LatLng(12.001, 77);
    expect(travelBearing(north, me), closeTo(0, 0.5));
    expect(travelBearing(routeSegments([fix(12.001, 0), fix(12, 5)]), const LatLng(12, 77)), closeTo(180, 0.5));
    expect(travelBearing(north, me, heading: 90, speed: 3), 90);
    expect(travelBearing(north, me, heading: 90, speed: 0), closeTo(0, 0.5));
    expect(travelBearing(north, me, heading: 0, speed: 3), closeTo(0, 0.5));
    expect(travelBearing([], me, heading: -1, speed: 3), isNull);
    // After a GPS jump the old line says nothing about where they are heading now.
    expect(travelBearing(north, const LatLng(13, 77)), isNull);
  });

  testWidgets('the pointer turns to the bearing and hides without one', (tester) async {
    Future<void> show(double? bearing) => tester.pumpWidget(Directionality(
          textDirection: TextDirection.ltr,
          child: Center(child: SizedBox.square(dimension: MapBadge.personSize, child: MapBadge(bearing: bearing))),
        ));
    await show(90);
    final pointer = find.byKey(const Key('travel-pointer'));
    // Pointing east: the top of the pointer is now on the right.
    final turn = tester.widget<Transform>(pointer).transform;
    expect(turn.entry(0, 1), closeTo(-1, 0.001));
    expect(turn.entry(1, 0), closeTo(1, 0.001));
    await show(null);
    expect(pointer, findsNothing);
  });

  test('notification reflects the visible trip state', () {
    for (final state in {'checkin_due': 'Check-in', 'alert': 'Check-in missed', 'sos': 'SOS'}.entries) {
      expect(ForegroundTripService.statusText('Home', state.key), startsWith(state.value));
    }
    expect(ForegroundTripService.statusText('Home', 'active'), isNot(contains('SOS')));
  });
}
