import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:safecircle/core/widgets/map_credit.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/location/location_service.dart';
import 'package:safecircle/services/outbox/outbox_service.dart';

Position _fix(DateTime at, {double accuracy = 10}) => Position(
      latitude: 12.97,
      longitude: 77.59,
      timestamp: at,
      accuracy: accuracy,
      altitude: 0,
      altitudeAccuracy: 0,
      heading: 0,
      headingAccuracy: 0,
      speed: 0,
      speedAccuracy: 0,
    );

class _FakeGps extends GeolocatorPlatform {
  final Position first;
  final List<Position> next;
  _FakeGps(this.first, this.next);

  bool enabled = true;

  @override
  Future<bool> isLocationServiceEnabled() async => enabled;
  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;
  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) async => first;
  @override
  Stream<Position> getPositionStream({LocationSettings? locationSettings}) => Stream.fromIterable(next);
}

class _FakeOutbox extends OutboxService {
  final points = <Map<String, dynamic>>[];
  _FakeOutbox() : super(ApiClient());

  @override
  Future<void> enqueue(OutboxEntry entry) async =>
      points.addAll(List<Map<String, dynamic>>.from(entry.payload['points'] as List));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('a point carries the time of the fix, never a time in the future', () {
    final now = DateTime.utc(2026, 12, 10, 12);
    expect(fixTime(_fix(now.subtract(const Duration(seconds: 40))), now), '2026-12-10T11:59:20.000Z');
    expect(fixTime(_fix(now.add(const Duration(minutes: 5))), now), '2026-12-10T12:00:00.000Z');
  });

  test('location switched off during a trip shows, and sharing goes on once it is back', () async {
    final at = DateTime.now().toUtc().subtract(const Duration(seconds: 30));
    final gps = _FakeGps(_fix(at), [_fix(at.add(const Duration(seconds: 5)))]);
    GeolocatorPlatform.instance = gps;
    final outbox = _FakeOutbox();
    final service = LocationBatchService(outbox);
    const beat = Duration(milliseconds: 20);
    await service.startTracking('t1', interval: beat);
    gps.enabled = false;
    await Future<void>.delayed(beat * 5);
    expect(service.state.status, GpsStatus.serviceDisabled);

    final sent = outbox.points.length;
    gps.enabled = true;
    await Future<void>.delayed(beat * 5);
    expect(service.state.status, GpsStatus.on);
    expect(outbox.points.length, greaterThan(sent));
    service.stopTracking();
  });

  test('rough fixes are still sent, but stay off the line on the map', () async {
    final at = DateTime.now().toUtc().subtract(const Duration(seconds: 30));
    GeolocatorPlatform.instance = _FakeGps(_fix(at), [_fix(at.add(const Duration(seconds: 5)), accuracy: 800)]);
    final outbox = _FakeOutbox();
    final service = LocationBatchService(outbox);
    await service.startTracking('t1');
    await pumpEventQueue();
    await service.flushBatch();

    expect(outbox.points.map((p) => p['accuracy']), [10, 800]);
    expect(outbox.points.first['ts'], at.toIso8601String());
    expect(service.state.position!.accuracy, 800);
    expect(service.state.path, hasLength(1));
    service.stopTracking();
  });

  testWidgets('maps show the OpenStreetMap credit', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: FlutterMap(options: const MapOptions(initialCenter: LatLng(12.97, 77.59)), children: const [MapCredit()]),
    ));
    expect(find.text('\u00A9 OpenStreetMap contributors').hitTestable(), findsOneWidget);
  });
}
