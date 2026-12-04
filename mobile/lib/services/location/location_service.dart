import 'dart:async';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';
import '../outbox/outbox_service.dart';

class LocationBatchService {
  final OutboxService _outbox;
  final _uuid = const Uuid();
  final List<Map<String, dynamic>> _buffer = [];
  StreamSubscription<Position>? _posSub;
  Timer? _flushTimer;
  String? _activeTripId;

  LocationBatchService(this._outbox);

  Future<void> startTracking(String tripId, {Duration interval = const Duration(seconds: 10)}) async {
    stopTracking();
    _activeTripId = tripId;

    LocationPermission perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      return;
    }

    _posSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 5,
      ),
    ).listen((pos) {
      _buffer.add({
        'pointId': _uuid.v4(),
        'lat': pos.latitude,
        'lng': pos.longitude,
        'accuracy': pos.accuracy,
        'ts': DateTime.now().toUtc().toIso8601String(),
      });
    });

    _flushTimer = Timer.periodic(interval, (_) {
      unawaited(flushBatch());
    });
  }

  bool get isTracking => _activeTripId != null;

  /// Takes one fresh fix and sends it right away (used when the page becomes
  /// visible again on web, where background timers are throttled).
  Future<void> sendNow() async {
    if (_activeTripId == null) return;
    try {
      final pos = await Geolocator.getCurrentPosition();
      _buffer.add({
        'pointId': _uuid.v4(),
        'lat': pos.latitude,
        'lng': pos.longitude,
        'accuracy': pos.accuracy,
        'ts': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (_) {
      // Location unavailable; still flush whatever is buffered.
    }
    await flushBatch();
  }

  Future<void> flushBatch() async {
    final tripId = _activeTripId;
    if (tripId == null || _buffer.isEmpty) return;

    final batch = List<Map<String, dynamic>>.from(_buffer);
    _buffer.clear();

    await _outbox.enqueue(
      OutboxEntry(
        id: _uuid.v4(),
        type: 'locations',
        payload: {'tripId': tripId, 'points': batch},
        createdAt: DateTime.now().toUtc().toIso8601String(),
      ),
    );
  }

  void stopTracking() {
    _posSub?.cancel();
    _posSub = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _activeTripId = null;
    _buffer.clear();
  }
}
