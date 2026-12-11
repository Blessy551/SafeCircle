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

  OutboxService(this._api);

  Future<void> init() async {
    await Hive.initFlutter();
    _box = await Hive.openBox<Map>(_boxName);

    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (results.any((r) => r != ConnectivityResult.none)) {
        unawaited(flush());
      }
    });

    _sosRetryTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (hasPendingSos) {
        unawaited(flush());
      }
    });
  }

  bool get hasPendingSos {
    final box = _box;
    if (box == null) return false;
    return box.values.any((e) => e['type'] == 'sos');
  }

  int get pendingCount => _box?.length ?? 0;

  /// Drops everything still waiting to send, SOS included. Only for an explicit sign-out,
  /// after the user was warned; an expired session keeps the outbox.
  Future<void> clear() async {
    try {
      await _box?.clear();
    } catch (e) {
      debugPrint('Could not clear the outbox: $e');
    }
  }

  Future<void> enqueue(OutboxEntry entry) async {
    final box = _box ?? await Hive.openBox<Map>(_boxName);
    await box.put(entry.id, entry.toMap());
    unawaited(flush());
  }

  Future<void> flush() async {
    if (_flushing) return;
    final box = _box;
    if (box == null || box.isEmpty) return;

    _flushing = true;
    try {
      final entries = box.values.map(OutboxEntry.fromMap).toList();
      // SOS has top priority, then oldest first
      entries.sort((a, b) {
        if (a.type == 'sos' && b.type != 'sos') return -1;
        if (a.type != 'sos' && b.type == 'sos') return 1;
        return a.createdAt.compareTo(b.createdAt);
      });

      for (final entry in entries) {
        try {
          await _dispatch(entry);
          await box.delete(entry.id);
        } catch (_) {
          await box.put(
            entry.id,
            OutboxEntry(
              id: entry.id,
              type: entry.type,
              payload: entry.payload,
              createdAt: entry.createdAt,
              attempts: entry.attempts + 1,
            ).toMap(),
          );
        }
      }
    } finally {
      _flushing = false;
    }
  }

  Future<void> _dispatch(OutboxEntry entry) async {
    final tripId = entry.payload['tripId'] as String?;
    switch (entry.type) {
      case 'sos':
        // No trip running when SOS was pressed: the server opens an emergency trip.
        await _api.request('POST', tripId == null ? '/me/sos' : '/trips/$tripId/sos', body: queuedSosBody(entry));
        break;
      case 'locations':
        await _api.request('POST', '/trips/$tripId/locations', body: {
          'points': entry.payload['points'],
        });
        break;
      case 'checkin':
        await _api.request('POST', '/trips/$tripId/checkin', body: {
          'checkinId': entry.id,
          'answer': entry.payload['answer'],
        });
        break;
    }
  }

  void dispose() {
    _connSub?.cancel();
    _sosRetryTimer?.cancel();
  }
}
