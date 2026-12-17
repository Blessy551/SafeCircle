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

  test('notification reflects the visible trip state', () {
    for (final state in {'checkin_due': 'Check-in', 'alert': 'Alert', 'sos': 'SOS'}.entries) {
      expect(ForegroundTripService.statusText('Home', state.key), startsWith(state.value));
    }
    expect(ForegroundTripService.statusText('Home', 'active'), isNot(contains('SOS')));
  });
}
