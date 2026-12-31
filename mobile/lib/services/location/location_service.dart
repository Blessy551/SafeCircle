import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:uuid/uuid.dart';
import '../outbox/outbox_service.dart';
import 'position_within.dart';

enum GpsStatus { off, starting, on, denied, serviceDisabled }

/// What the trip screen shows: is GPS on, where are we, when did the circle last get a point.
class GpsState {
  final GpsStatus status;
  final Position? position;
  final DateTime? lastSentAt;
  final List<Position> path;

  const GpsState({
    this.status = GpsStatus.off,
    this.position,
    this.lastSentAt,
    this.path = const [],
  });

  GpsState copyWith({GpsStatus? status, Position? position, DateTime? lastSentAt, List<Position>? path}) {
    return GpsState(
      status: status ?? this.status,
      position: position ?? this.position,
      lastSentAt: lastSentAt ?? this.lastSentAt,
      path: path ?? this.path,
    );
  }
}

/// When the fix was taken, not when we got it. A clock that runs ahead must not make a point look
/// newer than the ones after it, so a time in the future becomes [now].
String fixTime(Position pos, DateTime now) =>
    (pos.timestamp.isAfter(now) ? now : pos.timestamp).toUtc().toIso8601String();

/// Fixes rougher than this stay off the line on the map. They are still sent: the server decides
/// what followers see, because only it knows for certain whether there is an SOS.
const double maxAccuracyMeters = 100;

/// On Android: high accuracy, 15 m filter, a fix every 10 s. No foregroundNotificationConfig: the
/// trip's own foreground service already keeps the process alive, and a second one would mean a
/// second notification. The browser keeps its 5 m filter.
LocationSettings tripLocationSettings() {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    return AndroidSettings(
      accuracy: LocationAccuracy.high,
      distanceFilter: 15,
      intervalDuration: const Duration(seconds: 10),
    );
  }
  return const LocationSettings(accuracy: LocationAccuracy.high, distanceFilter: 5);
}

class LocationBatchService {
  final OutboxService _outbox;
  final _uuid = const Uuid();
  final List<Map<String, dynamic>> _buffer = [];
  final _states = StreamController<GpsState>.broadcast();
  StreamSubscription<Position>? _posSub;
  StreamSubscription<String>? _receipts;
  Timer? _flushTimer;
  String? _activeTripId;
  int _session = 0;
  GpsState _state = const GpsState();

  LocationBatchService(this._outbox);

  Stream<GpsState> get states => _states.stream;
  GpsState get state => _state;
  String? get activeTripId => _activeTripId;
  bool get isTracking => _activeTripId != null && _state.status == GpsStatus.on;

  void _emit(GpsState next) {
    _state = next;
    _states.add(next);
  }

  /// Starts sending this device's position for [tripId]. Returns the resulting status,
  /// so the caller can tell the user when location is off or blocked.
  Future<GpsStatus> startTracking(String tripId, {Duration interval = const Duration(seconds: 10)}) async {
    stopTracking();
    final session = _session;
    _activeTripId = tripId;
    _receipts = _outbox.locationDelivered.listen((id) {
      if (session == _session && id == tripId) _emit(_state.copyWith(lastSentAt: DateTime.now()));
    });
    _emit(const GpsState(status: GpsStatus.starting));
    _flushTimer = Timer.periodic(interval, (_) {
      unawaited(_checkAccess());
      unawaited(flushBatch());
    });

    final enabled = await Geolocator.isLocationServiceEnabled();
    if (session != _session) return GpsStatus.off;
    if (!enabled) {
      _emit(const GpsState(status: GpsStatus.serviceDisabled));
      return GpsStatus.serviceDisabled;
    }

    var perm = await Geolocator.checkPermission();
    if (session != _session) return GpsStatus.off;
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (session != _session) return GpsStatus.off;
    if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
      _emit(const GpsState(status: GpsStatus.denied));
      return GpsStatus.denied;
    }

    _emit(_state.copyWith(status: GpsStatus.on));

    // Send a first fix right away so the circle sees the trip start where the user is.
    try {
      final first = await positionWithin(
        const Duration(seconds: 10),
        accuracy: LocationAccuracy.high,
        maxAge: const Duration(seconds: 30),
      );
      if (session != _session) return GpsStatus.off;
      _record(first);
      await flushBatch();
    } catch (_) {
      // No fix yet; the stream below keeps trying.
    }

    if (session != _session) return GpsStatus.off;
    if (_state.status == GpsStatus.on) _listen(session);
    return _state.status;
  }

  void _listen(int session) {
    _posSub?.cancel();
    _posSub = Geolocator.getPositionStream(locationSettings: tripLocationSettings()).listen(
      (pos) { if (session == _session) _record(pos); },
      onError: (Object e) {
        debugPrint('Location stream error: $e');
        if (session == _session) unawaited(_checkAccess());
      },
    );
  }

  /// Location can be switched off, or on again, in the middle of a trip. Nothing tells the app
  /// reliably on every phone, so this looks with every upload and picks up where it stopped.
  Future<void> _checkAccess() async {
    final session = _session;
    final before = _state.status;
    if (before == GpsStatus.off || before == GpsStatus.starting) return;
    final GpsStatus now;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        now = GpsStatus.serviceDisabled;
      } else {
        now = switch (await Geolocator.checkPermission()) {
          LocationPermission.always || LocationPermission.whileInUse => GpsStatus.on,
          LocationPermission.deniedForever => GpsStatus.denied,
          // Some browsers answer this while they do share the location.
          _ => before == GpsStatus.on ? GpsStatus.on : GpsStatus.denied,
        };
      }
    } catch (e) {
      debugPrint('Could not check location access: $e');
      return;
    }
    if (session != _session || _state.status != before || now == before) return;
    _emit(_state.copyWith(status: now));
    if (now == GpsStatus.on) {
      _listen(session);
    } else {
      unawaited(_posSub?.cancel());
      _posSub = null;
    }
  }

  void _record(Position pos) {
    if (_activeTripId == null) return;
    final prior = _state.position;
    if (prior != null && pos.timestamp.isBefore(prior.timestamp)) return;
    _buffer.add({
      'pointId': _uuid.v4(),
      'lat': pos.latitude,
      'lng': pos.longitude,
      'accuracy': pos.accuracy,
      'ts': fixTime(pos, DateTime.now()),
    });
    final path = [..._state.path, if (pos.accuracy <= maxAccuracyMeters) pos];
    _emit(_state.copyWith(
      position: pos,
      path: path.length > 500 ? path.sublist(path.length - 500) : path,
    ));
  }

  /// Takes one fresh fix and sends it right away (used when the page becomes
  /// visible again on web, where background timers are throttled).
  Future<void> sendNow() async {
    if (_activeTripId == null) return;
    try {
      final session = _session;
      final pos = await positionWithin(const Duration(seconds: 10), maxAge: const Duration(seconds: 30));
      if (session != _session) return;
      _record(pos);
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
    _session++;
    _receipts?.cancel();
    _receipts = null;
    _posSub?.cancel();
    _posSub = null;
    _flushTimer?.cancel();
    _flushTimer = null;
    _activeTripId = null;
    _buffer.clear();
    _emit(const GpsState());
  }
}
