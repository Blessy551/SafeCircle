import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:http/http.dart' as http;
import '../../core/config/app_config.dart';
import 'token_store.dart';

class ApiException implements Exception {
  final int statusCode;
  final String code;
  final String message;

  ApiException(this.statusCode, this.code, this.message);

  @override
  String toString() => message;
}

class ApiClient {
  ApiClient({TokenStore? tokenStore}) : _tokens = tokenStore ?? TokenStore.forPlatform();

  final TokenStore _tokens;

  /// How long one /auth/refresh call may take. Shorter in tests.
  @visibleForTesting
  Duration refreshTimeout = const Duration(seconds: 10);

  String? _accessToken;
  String? _refreshToken;
  int _session = 0;
  int get session => _session;

  // Local queue partition only. The server authenticates every request.
  static String? _subject(String? token) {
    final parts = token?.split('.');
    if (parts == null || parts.length != 3) return null;
    try {
      final payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      final id = payload is Map ? payload['sub'] : null;
      return id is String && id.isNotEmpty ? id : null;
    } on FormatException {
      return null;
    }
  }

  String? get accountId => _subject(_accessToken);

  /// The refresh in flight. Every 401 that arrives meanwhile waits for this same one.
  Future<bool>? _refreshing;

  final _sessionExpired = StreamController<void>.broadcast();

  /// Fires once the session cannot be renewed and the tokens were cleared.
  Stream<void> get sessionExpired => _sessionExpired.stream;

  Future<void> loadTokens() async {
    final session = _session;
    final (access, refresh) = await _tokens.read();
    if (_session != session) return;
    _accessToken = access;
    _refreshToken = refresh;
  }

  String? get accessToken => _accessToken;

  /// For signing out, so the server can end this session.
  String? get refreshToken => _refreshToken;

  bool get isAuthenticated => _accessToken != null && _accessToken!.isNotEmpty;

  Future<void> saveTokens(String access, String refresh) async {
    _session++;
    _refreshing = null;
    await _storeTokens(access, refresh);
  }

  Future<void> _storeTokens(String access, String refresh) async {
    _accessToken = access;
    _refreshToken = refresh;
    await _tokens.write(access, refresh);
  }

  Future<void> clearTokens() async {
    _session++;
    _refreshing = null;
    _accessToken = null;
    _refreshToken = null;
    await _tokens.clear();
  }

  Future<Map<String, dynamic>> request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    bool auth = true,
    Duration? timeout,
  }) async {
    final uri = Uri.parse('${AppConfig.apiBaseUrl}$path');
    final sentToken = _accessToken;
    final session = _session;
    void checkSession() {
      if (auth && _session != session) {
        throw ApiException(401, 'SESSION_CHANGED', 'This session has ended.');
      }
    }
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (auth && sentToken != null) 'Authorization': 'Bearer $sentToken',
    };

    http.Response res = await _sendWithin(timeout, method, uri, headers, body);

    checkSession();
    if (res.statusCode == 401 && auth && sentToken != null) {
      final refreshed = await renewSession(sentToken);
      checkSession();
      if (refreshed) {
        headers['Authorization'] = 'Bearer $_accessToken';
        res = await _sendWithin(timeout, method, uri, headers, body);
      }
    }

    checkSession();
    if (res.statusCode == 204) return {};

    final decoded = _decode(res);

    if (res.statusCode >= 400) {
      final err = decoded['error'] as Map<String, dynamic>?;
      throw ApiException(
        res.statusCode,
        (err?['code'] as String?) ?? 'REQUEST_FAILED',
        (err?['message'] as String?) ?? 'Something went wrong. Please try again.',
      );
    }

    return decoded;
  }

  /// A body that is not a JSON object (a proxy error page while the server restarts, a cut-off
  /// reply) becomes an [ApiException], so screens show a sentence instead of a parser error.
  Map<String, dynamic> _decode(http.Response res) {
    if (res.body.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
    } on FormatException {
      // Falls through to the error below.
    }
    throw ApiException(
      res.statusCode,
      'BAD_RESPONSE',
      'SafeCircle is not answering properly right now. Please try again in a minute.',
    );
  }

  /// Callers that opt in to a [timeout] get an [ApiException] when it passes. No connection
  /// also becomes an [ApiException], with a message a person can act on.
  Future<http.Response> _sendWithin(
    Duration? timeout,
    String method,
    Uri uri,
    Map<String, String> headers,
    Map<String, dynamic>? body,
  ) async {
    final pending = _send(method, uri, headers, body);
    try {
      return await (timeout == null ? pending : pending.timeout(timeout));
    } on TimeoutException {
      throw ApiException(408, 'TIMEOUT', 'The server took too long to answer. Please try again.');
    } on http.ClientException catch (e) {
      debugPrint('Request to ${uri.path} failed: $e');
      throw ApiException(0, 'NETWORK', 'Could not reach SafeCircle. Check your connection and try again.');
    }
  }

  Future<http.Response> _send(
    String method,
    Uri uri,
    Map<String, String> headers,
    Map<String, dynamic>? body,
  ) {
    final encoded = body != null ? jsonEncode(body) : null;
    switch (method) {
      case 'GET':
        return http.get(uri, headers: headers);
      case 'POST':
        return http.post(uri, headers: headers, body: encoded);
      case 'PUT':
        return http.put(uri, headers: headers, body: encoded);
      case 'DELETE':
        return http.delete(uri, headers: headers, body: encoded);
      default:
        throw UnsupportedError('Unsupported method $method');
    }
  }

  /// Gets a working access token after [rejectedToken] was refused. Only one refresh runs at a
  /// time; callers that arrive meanwhile share its result.
  Future<bool> renewSession(String? rejectedToken) {
    final session = _session;
    return _refreshing ??= _renew(rejectedToken, session).whenComplete(() {
      if (_session == session) _refreshing = null;
    });
  }

  Future<bool> _renew(String? rejectedToken, int session) async {
    // Another tab may already have rotated the tokens; then just use its new ones.
    final (storedAccess, storedRefresh) = await _tokens.read();
    if (session != _session || _accessToken == null) return false;
    if (storedAccess == null || storedAccess.isEmpty || _subject(storedAccess) != accountId) {
      // Another tab signed out or changed accounts. Never replay the request as that user.
      _session++;
      _refreshing = null;
      _accessToken = null;
      _refreshToken = null;
      _sessionExpired.add(null);
      return false;
    }
    if (storedAccess != rejectedToken) {
      _accessToken = storedAccess;
      _refreshToken = storedRefresh;
      return true;
    }
    if (_accessToken != null && _accessToken != rejectedToken) return true;
    final refreshToken = storedRefresh ?? _refreshToken;
    if (refreshToken == null) {
      // Nothing left to renew with: only signing in again helps.
      await _expire();
      return false;
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      if (_session != session) return false;
      final http.Response res;
      try {
        res = await http
            .post(
              Uri.parse('${AppConfig.apiBaseUrl}/auth/refresh'),
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({'refreshToken': refreshToken}),
            )
            .timeout(refreshTimeout);
      } on TimeoutException {
        debugPrint('Session refresh timed out (attempt ${attempt + 1}).');
        continue;
      } catch (e) {
        // Offline: keep the session and try again on the next request.
        debugPrint('Session refresh failed to reach the server: $e');
        return false;
      }
      if (_session != session) return false;
      final (latest, _) = await _tokens.read();
      if (_session != session || latest != storedAccess) return false;
      if (res.statusCode == 200) {
        final data = _decode(res);
        final access = data['accessToken'];
        final refresh = data['refreshToken'];
        if (access is! String || refresh is! String || _subject(access) != accountId) return false;
        await _storeTokens(access, refresh);
        return true;
      }
      if (res.statusCode == 400 || res.statusCode == 401 || res.statusCode == 403) {
        await _expire();
        return false;
      }
      // 429 or 5xx (for example during a deploy): not the session's fault, keep it.
      debugPrint('Session refresh answered ${res.statusCode}; keeping the session.');
      return false;
    }
    // Only the server saying the refresh token is bad ends the session. A slow server does not:
    // keep the tokens and try again on the next request.
    debugPrint('Session refresh timed out twice; keeping the session.');
    return false;
  }

  Future<void> _expire() async {
    await clearTokens();
    _sessionExpired.add(null);
  }
}
