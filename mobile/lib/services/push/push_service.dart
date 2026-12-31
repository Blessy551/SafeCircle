import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../api/api_client.dart';

/// One push as the app sees it: Firebase's id for it and the data the server sent along.
typedef PushEvent = ({String? id, Map<String, dynamic> data});

/// Firebase Cloud Messaging behind an interface, so everything around it can be tested.
abstract class PushMessaging {
  /// Creates the notification channels and starts Firebase. Throws when it cannot.
  Future<void> start();
  Future<String?> getToken();
  Future<void> deleteToken();
  Stream<String> get tokenRefresh;

  /// Pushes that arrive while the app is on screen. Android shows no notification for these.
  Stream<PushEvent> get received;

  /// Taps on a notification while the app was in the background.
  Stream<PushEvent> get opened;

  /// The tap that opened the app, or that reopened it after it was swiped away during a trip.
  Future<PushEvent?> initialTap();
}

/// Keeps the server's list of phones right: this phone's token is there while someone is signed in
/// on it, and gone after they sign out. Every failure is caught. Without push the app still polls.
class PushService {
  /// Set while a token may still be known to Firebase, so a clean-up that failed offline is retried.
  static const _registeredKey = 'push.registered';
  static const _lastTapKey = 'push.lastTap';
  static const _timeout = Duration(seconds: 12);

  final ApiClient _api;
  final PushMessaging _messaging;
  final Stream<List<ConnectivityResult>> Function() _connectivity;

  PushService(this._api, this._messaging, {Stream<List<ConnectivityResult>> Function()? connectivity})
      : _connectivity = connectivity ?? (() => Connectivity().onConnectivityChanged);

  final _subs = <StreamSubscription<void>>[];
  final _received = StreamController<void>.broadcast();
  AppLifecycleListener? _lifecycle;
  bool _ready = false;
  String? _token;

  /// The session and token the server last accepted.
  (int, String)? _sent;
  bool? _signedIn;

  /// Token work runs one at a time, so signing in right after signing out cannot mix the two up.
  Future<void> _queue = Future.value();

  /// Taps wait here until the app listens. It does so once the first screen is up.
  late final StreamController<Map<String, dynamic>> _taps = StreamController();

  /// The app is on screen and there is news.
  Stream<void> get received => _received.stream;

  /// The data of each tapped notification, once per tap.
  Stream<Map<String, dynamic>> get taps => _taps.stream;

  /// Never throws. main() does not wait for it.
  Future<void> start() async {
    try {
      await _messaging.start();
      _ready = true;
      _subs
        ..add(_messaging.tokenRefresh.listen((token) {
          _token = token;
          unawaited(sync());
        }))
        ..add(_messaging.received.listen((_) => _received.add(null)))
        ..add(_messaging.opened.listen((e) => unawaited(_onTap(e))))
        ..add(_connectivity().listen((r) {
          if (r.any((c) => c != ConnectivityResult.none)) unawaited(sync());
        }));
      // MainActivity keeps the engine when the app is swiped away during a trip. A tap that brings
      // the app back then only shows up as another "initial" message.
      _lifecycle = AppLifecycleListener(onResume: () => unawaited(_checkInitialTap()));
      unawaited(_checkInitialTap());
      await sync();
    } catch (e) {
      debugPrint('Push notifications unavailable: ${e.runtimeType}');
    }
  }

  void onAuth({required bool signedIn}) {
    if (_signedIn == signedIn) return;
    _signedIn = signedIn;
    unawaited(sync());
  }

  /// Signed in: makes sure the server has this phone's token. Signed out: makes sure the phone
  /// stops getting pushes. Safe to call at any time; it does nothing when all is in order.
  Future<void> sync() => _queue = _queue.then((_) => _sync());

  Future<void> _sync() async {
    if (!_ready) return;
    try {
      if (_api.isAuthenticated) {
        await _register();
      } else {
        await _forgetOnPhone();
      }
    } catch (e) {
      // Tried again when the network returns and at the next start.
      debugPrint('Could not update the push registration: ${e.runtimeType}');
    }
  }

  Future<void> _register() async {
    final token = _token ??= await _messaging.getToken().timeout(_timeout);
    final session = _api.session;
    if (token == null || _sent == (session, token) || !_api.isAuthenticated) return;
    await (await SharedPreferences.getInstance()).setBool(_registeredKey, true);
    await _api.request('POST', '/me/devices', body: {'token': token}, timeout: _timeout);
    _sent = (session, token);
  }

  /// Ends the token itself, so even a server that was never told cannot reach this phone.
  Future<void> _forgetOnPhone() async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getBool(_registeredKey) != true) return;
    _token = null;
    _sent = null;
    await _messaging.deleteToken().timeout(_timeout);
    await prefs.remove(_registeredKey);
  }

  /// Signing out or deleting the account: the server forgets this phone. Call it before the
  /// session is cleared. The request goes out with the session it was called in.
  void forgetOnServer() {
    final token = _token;
    if (token == null || !_api.isAuthenticated) return;
    unawaited(() async {
      try {
        await _api.request('DELETE', '/me/devices', body: {'token': token}, timeout: _timeout);
      } catch (e) {
        debugPrint('Could not remove this phone on the server: ${e.runtimeType}');
      }
    }());
  }

  Future<void> _checkInitialTap() async {
    try {
      final tap = await _messaging.initialTap();
      if (tap != null) await _onTap(tap);
    } catch (e) {
      debugPrint('Could not read the tapped notification: ${e.runtimeType}');
    }
  }

  String? _lastTap;

  /// Firebase can report one tap more than once, also after a restart from Recents.
  Future<void> _onTap(PushEvent tap) async {
    if (tap.id != null) {
      if (tap.id == _lastTap) return;
      _lastTap = tap.id;
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_lastTapKey) == tap.id) return;
      await prefs.setString(_lastTapKey, tap.id!);
    }
    if (!_taps.isClosed) _taps.add(tap.data);
  }

  void dispose() {
    for (final sub in _subs) {
      sub.cancel();
    }
    _lifecycle?.dispose();
    _received.close();
    _taps.close();
  }
}

/// Set up in main() on Android; null on the website and in tests.
final pushServiceProvider = Provider<PushService?>((ref) => null);
