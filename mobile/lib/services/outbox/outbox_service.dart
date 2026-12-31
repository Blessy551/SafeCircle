import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:hive_flutter/hive_flutter.dart';
import '../api/api_client.dart';

class OutboxEntry {
  final String id;
  final String type; // 'sos' | 'locations' | 'checkin'
  final Map<String, dynamic> payload;
  final String createdAt;
  final int attempts;

  OutboxEntry({
    required this.id,
    required this.type,
    required this.payload,
    required this.createdAt,
    this.attempts = 0,
  });

  Map<String, dynamic> toMap() => {
        'id': id,
        'type': type,
        'payload': payload,
        'createdAt': createdAt,
        'attempts': attempts,
      };

  factory OutboxEntry.fromMap(Map<dynamic, dynamic> map) => OutboxEntry(
        id: map['id'] as String,
        type: map['type'] as String,
        payload: Map<String, dynamic>.from(map['payload'] as Map),
        createdAt: map['createdAt'] as String,
        attempts: (map['attempts'] as int?) ?? 0,
      );
}

/// A queued check-in answer as sent to the server, with how long it waited.
Map<String, dynamic> queuedCheckinBody(OutboxEntry entry, DateTime now) {
  final at = DateTime.tryParse(entry.createdAt);
  final waited = at == null ? 0 : now.toUtc().difference(at).inMilliseconds;
  return {
    'checkinId': entry.id,
    'answer': entry.payload['answer'],
    'pressedAt': entry.createdAt,
    'queuedForMs': waited < 0 ? 0 : waited,
    if (entry.payload['location'] != null) 'location': entry.payload['location'],
  };
}

/// A queued SOS as sent to the server. It may have waited offline, so it says when it was pressed.
Map<String, dynamic> queuedSosBody(OutboxEntry entry) => {
      'sosId': entry.id,
      'triggeredBy': entry.payload['triggeredBy'],
      'pressedAt': entry.createdAt,
      if (entry.payload['location'] != null) 'location': entry.payload['location'],
    };

class OutboxService {
  static const _boxName = 'safecircle_outbox';
  final ApiClient _api;
  Box<Map>? _box;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  Timer? _sosRetryTimer;
  bool _flushing = false;
  bool _flushAgain = false;
  int _generation = 0;
  String? _lastDeliveredHelp;

  /// Saved while something else is sending them. Held in memory only, so after the app is
  /// killed the queue sends them.
  final _held = <String>{};
  int get generation => _generation;
  final _delivered = StreamController<void>.broadcast();
  final _uploads = StreamController<String>.broadcast();
  final _extensionRefused = StreamController<String>.broadcast();

  /// The trip whose "Not yet" answer was refused: it has no extensions left.
  Stream<String> get extensionRefused => _extensionRefused.stream;
  final _tripChanged = StreamController<Map<String, dynamic>>.broadcast();

  /// The trip as the server has it after a "Not yet" answer, with the new arrival time.
  Stream<Map<String, dynamic>> get tripChanged => _tripChanged.stream;
  final _sosRefused = StreamController<String>.broadcast();

  /// A saved SOS that the server answered but did not take, once per SOS, with what to tell the
  /// traveller. They may still think it is only waiting for a signal.
  Stream<String> get sosRefused => _sosRefused.stream;
  Stream<String> get locationDelivered => _uploads.stream;
  Stream<void> get emergencyDelivered => _delivered.stream;

  OutboxService(this._api, {Box<Map>? box}) : _box = box;

  bool _owned(Map entry) => _api.accountId != null && entry['accountId'] == _api.accountId;

  // Older builds had one queue per device. Bind it only to the session present
  // at upgrade. Never hand unclaimed items to the next person who logs in.
  Future<void> bindLegacyEntries() async {
    final box = _box;
    if (box == null) return;
    final account = _api.accountId;
    for (final key in box.keys.toList()) {
      final entry = box.get(key);
      if (entry == null || entry.containsKey('accountId')) continue;
      await box.put(key, {...entry, 'accountId': account});
      if (account == null) debugPrint('Unclaimed offline entry retained on device.');
    }
  }

  Future<void> init() async {
    await Hive.initFlutter();
    _box = await Hive.openBox<Map>(_boxName);

    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (results.any((r) => r != ConnectivityResult.none)) {
        unawaited(flush());
      }
    });

    _sosRetryTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (pendingCount > 0) {
        unawaited(flush());
      }
    });
  }

  bool get hasPendingSos {
    final box = _box;
    if (box == null) return false;
    return box.values.any((e) => _owned(e) && _urgent(e));
  }

  int get pendingCount => _box?.values.where(_owned).length ?? 0;

  bool _urgent(Map e) => e['type'] == 'sos' ||
      (e['type'] == 'checkin' && (e['payload'] as Map?)?['answer'] == 'help');

  /// Drops everything still waiting to send, SOS included. Only for an explicit sign-out,
  /// after the user was warned; an expired session keeps the outbox.
  Future<void> clear() async {
    try {
      _generation++;
      _lastDeliveredHelp = null;
      final box = _box;
      if (box == null) return;
      await box.deleteAll(box.keys.where((key) => _owned(box.get(key)!)).toList());
    } catch (e) {
      debugPrint('Could not clear the outbox: $e');
    }
  }

  Future<void> enqueue(OutboxEntry entry) async {
    await enqueueFor(entry, _api.accountId, _generation);
  }

  Future<void> enqueueFor(OutboxEntry entry, String? account, int generation) async {
    await _save(entry, account, generation);
    unawaited(flush());
  }

  Future<void> _save(OutboxEntry entry, String? account, int generation) async {
    if (generation != _generation) throw StateError('The queue was cleared.');
    if (account == null) throw StateError('Sign in to save a pending request.');
    final box = _box ??= await Hive.openBox<Map>(_boxName);
    await box.put(entry.id, {...entry.toMap(), 'accountId': account});
  }

  /// Saves [entry] without sending it: the caller is sending it right now. Call [discard] once
  /// the server has it, or [release] to let the queue take over.
  Future<void> hold(OutboxEntry entry, String? account, int generation) async {
    _held.add(entry.id);
    try {
      await _save(entry, account, generation);
    } catch (_) {
      _held.remove(entry.id);
      rethrow;
    }
  }

  void release(String id) {
    _held.remove(id);
    unawaited(flush());
  }

  Future<void> discard(String id) async {
    try {
      await _box?.delete(id);
    } catch (e) {
      // Sent twice at worst: the server knows it by its id.
      debugPrint('Could not remove a sent entry: $e');
    }
    _held.remove(id);
  }

  /// Observe the original help request without creating a second SOS.
  Future<bool> waitForHelp(String id) async {
    final box = _box;
    if (box == null) return false;
    final session = _api.session;
    final generation = _generation;
    for (var i = 0; i < 40; i++) {
      if (session != _api.session || generation != _generation) return false;
      final entry = box.get(id);
      if (entry == null) return _lastDeliveredHelp == id;
      if (!_owned(entry) || (entry['attempts'] as int? ?? 0) > 0) return false;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    return false;
  }

  Future<void> flush() async {
    if (_flushing) {
      _flushAgain = true;
      return;
    }
    final box = _box;
    if (box == null || box.isEmpty || _api.accountId == null) return;

    _flushing = true;
    final generation = _generation;
    final session = _api.session;
    bool valid() => generation == _generation && session == _api.session;
    try {
      final entries = box.values.where((e) => _owned(e) && !_held.contains(e['id'])).toList();
      entries.sort((a, b) {
        if (_urgent(a) != _urgent(b)) return _urgent(a) ? -1 : 1;
        return (a['createdAt'] as String).compareTo(b['createdAt'] as String);
      });
      var deferUploads = false;
      for (var i = 0; i < entries.length; i++) {
        final raw = entries[i];
        if (!valid()) return;
        if (!_urgent(raw) && (deferUploads || (_flushAgain && hasPendingSos))) break;
        final entry = OutboxEntry.fromMap(raw);
        final ids = [entry.id];
        // Combine adjacent GPS batches for this trip. Keep all original keys
        // until the server accepts the upload so timeouts are safe to retry.
        if (entry.type == 'locations' && raw['separate'] != true) {
          final points = List<Object?>.from(entry.payload['points'] as List);
          while (i + 1 < entries.length && points.length < 200) {
            final next = entries[i + 1];
            if (next['type'] != 'locations' || next['separate'] == true) break;
            final payload = next['payload'] as Map;
            if (payload['tripId'] != entry.payload['tripId']) break;
            final extra = payload['points'] as List;
            if (points.length + extra.length > 200) break;
            points.addAll(extra);
            ids.add(next['id'] as String);
            i++;
          }
          entry.payload['points'] = points;
        }
        try {
          await _dispatch(entry);
          if (!valid()) return;
          if (entry.type == 'checkin' && _urgent(raw)) _lastDeliveredHelp = entry.id;
          await box.deleteAll(ids);
          if (valid() && entry.type == 'locations') _uploads.add(entry.payload['tripId'] as String);
          if (valid() && _urgent(raw)) _delivered.add(null);
        } catch (error) {
          if (!valid() || !box.containsKey(entry.id)) return;
          // Only discard known permanent failures on non-emergency work.
          if (!_urgent(raw) && error is ApiException &&
              const {'TRIP_ENDED', 'TRIP_NOT_FOUND', 'MAX_EXTENSIONS_REACHED',
                'INVALID_TRIP_TRANSITION'}.contains(error.code)) {
            await box.deleteAll(ids);
            if (error.code == 'MAX_EXTENSIONS_REACHED') _extensionRefused.add(entry.payload['tripId'] as String);
            continue;
          }
          final refused = _urgent(raw) && error is ApiException && _isRefusal(error);
          if (refused && error.code == 'NO_CONTACTS') {
            // The same as an SOS sent directly: there is nobody it could ever reach.
            await box.deleteAll(ids);
            _sosRefused.add('Your SOS did not reach anyone, because nobody is in your circle yet. Call 112 now.');
            continue;
          }
          if (refused && raw['told'] != true) {
            _sosRefused.add('Your SOS has not been delivered. The app keeps trying. Call 112 if you need help now.');
          }
          debugPrint('Offline ${entry.type} delivery deferred: ${error.runtimeType}');
          await box.put(entry.id, {
            ...raw, 'attempts': entry.attempts + 1,
            if (refused) 'told': true,
            if (error is ApiException && error.statusCode == 400) 'separate': true,
          });
          if (error is ApiException && (error.statusCode == 0 || error.statusCode == 408)) {
            deferUploads = true;
          }
        }
      }
    } finally {
      _flushing = false;
      if (_flushAgain) {
        _flushAgain = false;
        unawaited(flush());
      }
    }
  }

  /// The server said no, as opposed to no signal, a busy server or a session being renewed.
  static bool _isRefusal(ApiException e) =>
      e.statusCode >= 400 && e.statusCode < 500 && !const {401, 408, 429}.contains(e.statusCode);

  Future<void> _dispatch(OutboxEntry entry) async {
    final tripId = entry.payload['tripId'] as String?;
    switch (entry.type) {
      case 'sos':
        // No trip running when SOS was pressed: the server opens an emergency trip.
        await _api.request('POST', tripId == null ? '/me/sos' : '/trips/$tripId/sos', body: queuedSosBody(entry), timeout: const Duration(seconds: 8));
        break;
      case 'locations':
        final points = entry.payload['points'] as List;
        final session = _api.session;
        for (var start = 0; start < points.length; start += 200) {
          if (_api.session != session) return;
          await _api.request('POST', '/trips/$tripId/locations', body: {
            'points': points.skip(start).take(200).toList(),
          }, timeout: const Duration(seconds: 8));
        }
        break;
      case 'checkin':
        final session = _api.session;
        final res = await _api.request('POST', '/trips/$tripId/checkin',
            body: queuedCheckinBody(entry, DateTime.now()), timeout: const Duration(seconds: 8));
        if (_api.session != session) return;
        if (res['trip'] case final Map<String, dynamic> trip when !_urgent(entry.toMap())) _tripChanged.add(trip);
        break;
    }
  }

  void dispose() {
    _generation++;
    _uploads.close();
    _extensionRefused.close();
    _delivered.close();
    _sosRefused.close();
    _tripChanged.close();
    _connSub?.cancel();
    _sosRetryTimer?.cancel();
  }
}
