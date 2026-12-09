import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:safecircle/features/places/nearby_places_cache.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _home = LatLng(12.9716, 77.5946);
// About 330 m north of _home.
const _shop = LatLng(12.9746, 77.5946);
final _t0 = DateTime(2026, 12, 9, 10);

void main() {
  group('MotionTracker', () {
    test('turns still once, after two minutes within 100 m', () {
      final m = MotionTracker();
      expect(m.update(_home, _t0), isFalse);
      expect(m.update(const LatLng(12.9720, 77.5946), _t0.add(const Duration(seconds: 60))), isFalse);
      expect(m.isStill, isFalse);
      expect(m.update(_home, _t0.add(const Duration(seconds: 125))), isTrue);
      expect(m.isStill, isTrue);
      expect(m.update(_home, _t0.add(const Duration(seconds: 200))), isFalse, reason: 'reports the change once');
    });

    test('moving away resets the clock', () {
      final m = MotionTracker();
      m.update(_home, _t0);
      m.update(_home, _t0.add(const Duration(minutes: 3)));
      expect(m.isStill, isTrue);
      expect(m.update(_shop, _t0.add(const Duration(minutes: 4))), isFalse);
      expect(m.isStill, isFalse);
      expect(m.update(_shop, _t0.add(const Duration(minutes: 5))), isFalse);
      expect(m.update(_shop, _t0.add(const Duration(minutes: 6))), isTrue);
    });
  });

  group('NearbyPlacesCache', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    final places = [
      {'name': 'Far', 'lat': _shop.latitude, 'lng': _shop.longitude, 'distanceMeters': 1},
      {'name': 'Near', 'lat': _home.latitude, 'lng': _home.longitude, 'distanceMeters': 2},
    ];

    test('session answers are reused nearby but not saved on the device', () async {
      final cache = NearbyPlacesCache();
      cache.remember('police', CachedNearby(origin: _home, savedAt: _t0, places: places));
      expect(await cache.lookup('police', _home, _t0), isNotNull);
      expect(await cache.lookup('police', _shop, _t0), isNull, reason: 'too far from where it was fetched');
      expect(await cache.lookup('hospital', _home, _t0), isNull);
      expect(await NearbyPlacesCache().lookup('police', _home, _t0), isNull, reason: 'not on the device');
    });

    test('saved answers survive a new cache and expire after a day', () async {
      await NearbyPlacesCache().save('hospital', CachedNearby(origin: _home, savedAt: _t0, places: places));
      final fresh = NearbyPlacesCache();
      final hit = await fresh.lookup('hospital', _home, _t0.add(const Duration(hours: 1)));
      expect(hit?.places.map((p) => p['name']), ['Far', 'Near']);
      expect(await fresh.lookup('hospital', _home, _t0.add(const Duration(hours: 25))), isNull);
    });

    test('distances are measured from the current spot, nearest first', () {
      final sorted = withDistancesFrom(_home, places);
      expect(sorted.map((p) => p['name']), ['Near', 'Far']);
      expect(sorted.first['distanceMeters'], 0);
      expect(sorted.last['distanceMeters'], inInclusiveRange(320, 340));
    });
  });
}
