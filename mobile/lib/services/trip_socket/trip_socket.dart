import 'dart:async';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:latlong2/latlong.dart';
import 'package:socket_io_client/socket_io_client.dart' as io;
import '../../core/config/app_config.dart';
import '../../core/providers/app_providers.dart';
import '../location/location_service.dart';

/// Socket.IO lives at `origin/socket.io` (Caddy proxies it there), not under the /api prefix.
/// Passing the API URL itself would make the client treat "/api" as a namespace.
@visibleForTesting
String socketOrigin(String apiBaseUrl) => Uri.parse(apiBaseUrl).origin;

/// How someone in the circle answered: on the way, checking, or reached.
class TripAck {
  final String contactId;
  final String contactName;
  final String kind;

  const TripAck({required this.contactId, required this.contactName, this.kind = 'on_my_way'});

  factory TripAck.fromMap(Map<dynamic, dynamic> map) {
    final name = map['contactName'] as String? ?? 'Someone in your circle';
    return TripAck(
      contactId: map['contactId'] as String? ?? name,
      contactName: name,
      kind: map['kind'] as String? ?? 'on_my_way',
    );
  }

  /// The same words as the server's notice, so the two are not shown one after the other.
  String get text => switch (kind) {
        'checking' => '$contactName is checking on you.',
        'reached' => '$contactName has reached you.',
        _ => '$contactName is on the way.',
      };
}

/// What the server has pushed for the active trip.
class TripSocketState {
  final String? tripId;
  final String? status;
  final LatLng? position;

  /// One entry per contact, latest first.
  final List<TripAck> acks;

  /// The ack that just arrived; changes on every 'ack' event, even a repeat.
  final TripAck? latestAck;

  /// When the server stops waiting for the check-in answer, by this phone's clock.
  final DateTime? checkinEndsAt;

  /// The open check-in was asked because the traveller has not moved for a while.
  final bool checkinStalled;

  const TripSocketState({
    this.tripId,
    this.status,
    this.position,
    this.acks = const [],
    this.latestAck,
    this.checkinEndsAt,
    this.checkinStalled = false,
  });

  TripSocketState copyWith({
    String? status,
    LatLng? position,
    List<TripAck>? acks,
    TripAck? latestAck,
    DateTime? checkinEndsAt,
    bool? checkinStalled,
  }) {
    return TripSocketState(
      tripId: tripId,
      status: status ?? this.status,
      position: position ?? this.position,
      acks: acks ?? this.acks,
      latestAck: latestAck ?? this.latestAck,
      checkinEndsAt: checkinEndsAt ?? this.checkinEndsAt,
      checkinStalled: checkinStalled ?? this.checkinStalled,
    );
  }
}

/// The one socket for the active trip. TripRuntime connects it while a trip is open and the
/// user is signed in; screens only read its state. Every (re)connect joins the trip room again.
class TripSocketNotifier extends StateNotifier<TripSocketState> {
  final Ref _ref;
  io.Socket? _socket;
  int _statusRevision = 0;
  Timer? _heartbeat;

  TripSocketNotifier(this._ref) : super(const TripSocketState());

  void connect(String tripId) {
    if (_socket != null && state.tripId == tripId) return;
    disconnect();
    state = TripSocketState(tripId: tripId);

    final socket = io.io(
      socketOrigin(AppConfig.apiBaseUrl),
      io.OptionBuilder()
          .setPath('/socket.io')
          .setTransports(['websocket'])
          .disableAutoConnect()
          .enableReconnection()
          .enableForceNew()
          .build(),
    );
    _socket = socket;
    // 'connect' fires after every reconnect too, so the room is always joined again.
    socket.onConnect((_) => _join(socket, tripId, renewed: false));
    socket.on('status', (data) {
      if (!_isCurrent(socket)) return;
      final next = (data as Map<dynamic, dynamic>)['state'] as String?;
      if (next == null) return;
      _applyStatus(next);
      // Fetches how long there is to answer and which question it is.
      if (next == 'checkin_due') unawaited(_pulse(socket, tripId));
    });
    socket.on('ack', (data) {
      if (!_isCurrent(socket)) return;
      final ack = TripAck.fromMap(data as Map<dynamic, dynamic>);
      final others = state.acks.where((a) => a.contactId != ack.contactId);
      state = state.copyWith(acks: [ack, ...others], latestAck: ack);
    });
    socket.on('location', (data) {
      if (!_isCurrent(socket)) return;
      final map = data as Map<dynamic, dynamic>;
      state = state.copyWith(
        position: LatLng((map['lat'] as num).toDouble(), (map['lng'] as num).toDouble()),
      );
    });
    // GPS may stay still for hours. A small authenticated request also works
    // on connections where the websocket cannot stay open.
    _heartbeat = Timer.periodic(const Duration(seconds: 30), (_) => _pulse(socket, tripId));
    socket.connect();
  }

  /// Does not wait for the next beat: location was switched off or on, or a check-in is due.
  void beatNow() {
    final socket = _socket;
    final tripId = state.tripId;
    if (socket != null && tripId != null) unawaited(_pulse(socket, tripId));
  }

  Map<String, dynamic> _locationReport() => switch (_ref.read(locationBatchServiceProvider).state.status) {
        GpsStatus.denied || GpsStatus.serviceDisabled => {'locationOff': true},
        GpsStatus.on => {'locationOff': false},
        GpsStatus.off || GpsStatus.starting => const {},
      };

  Future<void> _pulse(io.Socket socket, String tripId) async {
    if (!_isCurrent(socket)) return;
    final revision = ++_statusRevision;
    try {
      final result = await _ref.read(apiClientProvider).request(
        'POST', '/trips/$tripId/heartbeat', body: _locationReport(), timeout: const Duration(seconds: 10),
      );
      if (!_isCurrent(socket) || revision != _statusRevision) return;
      final next = result['status'];
      if (next is String && next != state.status) _applyStatus(next);
      if (next == 'checkin_due') state = state.copyWith(checkinStalled: result['checkinStalled'] == true);
      if (result['checkinEndsInMs'] case final num ms) {
        state = state.copyWith(checkinEndsAt: DateTime.now().add(Duration(milliseconds: ms.round())));
      }
    } catch (error) {
      debugPrint('Trip heartbeat unavailable: ${error.runtimeType}');
    }
  }

  /// A status the app already has from the server's answer, shown before the socket repeats it.
  void showStatus(String tripId, String next) {
    if (state.tripId == tripId) _applyStatus(next);
  }

  void _applyStatus(String next) {
    _statusRevision++;
    _ref.read(checkinDueProvider.notifier).state = next == 'checkin_due';
    // The answers were to an SOS that is now stopped.
    final stopped = state.status == 'sos' && next != 'sos';
    state = state.copyWith(
      status: next,
      acks: stopped ? const [] : null,
      // The next question may be another one.
      checkinStalled: next == 'checkin_due' ? null : false,
    );
  }

  /// Joins with the access token as it is right now. An expired token gets one refresh and a retry.
  void _join(io.Socket socket, String tripId, {required bool renewed}) {
    final api = _ref.read(apiClientProvider);
    final token = api.accessToken;
    socket.emitWithAck('join_trip', {'tripId': tripId, 'token': token}, ack: (dynamic res) async {
      if (!_isCurrent(socket)) return;
      final map = res is Map ? res : const {};
      if (map['ok'] == true) {
        await _pulse(socket, tripId);
        return;
      }
      if (map['code'] == 'TOKEN_EXPIRED' && !renewed && await api.renewSession(token) && _isCurrent(socket)) {
        _join(socket, tripId, renewed: true);
        return;
      }
      debugPrint('Trip socket join refused: ${map['code']}');
    });
  }

  bool _isCurrent(io.Socket socket) => mounted && identical(socket, _socket);

  void disconnect() {
    _closeSocket();
    if (state.tripId != null) state = const TripSocketState();
  }

  void _closeSocket() {
    _heartbeat?.cancel();
    _heartbeat = null;
    final socket = _socket;
    _socket = null;
    socket?.disconnect();
    socket?.dispose();
  }

  @override
  void dispose() {
    _closeSocket();
    super.dispose();
  }
}

final tripSocketProvider = StateNotifierProvider<TripSocketNotifier, TripSocketState>(
  (ref) => TripSocketNotifier(ref),
);
