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

  /// The refresh in flight. Every 401 that arrives meanwhile waits for this same one.
  Future<bool>? _refreshing;

  final _sessionExpired = StreamController<void>.broadcast();

  /// Fires once the session cannot be renewed and the tokens were cleared.
  Stream<void> get sessionExpired => _sessionExpired.stream;

  Future<void> loadTokens() async {
    final (access, refresh) = await _tokens.read();
    _accessToken = access;
    _refreshToken = refresh;
  }

  String? get accessToken => _accessToken;

  bool get isAuthenticated => _accessToken != null && _accessToken!.isNotEmpty;

  Future<void> saveTokens(String access, String refresh) async {
    _accessToken = access;
    _refreshToken = refresh;
    await _tokens.write(access, refresh);
  }

  Future<void> clearTokens() async {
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
    final headers = <String, String>{
      'Content-Type': 'application/json',
      if (auth && sentToken != null) 'Authorization': 'Bearer $sentToken',
    };

    http.Response res = await _sendWithin(timeout, method, uri, headers, body);

    if (res.statusCode == 401 && auth && sentToken != null) {
      final refreshed = await renewSession(sentToken);
      if (refreshed) {
        headers['Authorization'] = 'Bearer $_accessToken';
        res = await _sendWithin(timeout, method, uri, headers, body);
      }
    }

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
    return _refreshing ??= _renew(rejectedToken).whenComplete(() => _refreshing = null);
  }

  Future<bool> _renew(String? rejectedToken) async {
    // Another tab may already have rotated the tokens; then just use its new ones.
    final (storedAccess, storedRefresh) = await _tokens.read();
    if (storedAccess != null && storedAccess.isNotEmpty && storedAccess != rejectedToken) {
      _accessToken = storedAccess;
      _refreshToken = storedRefresh;
      return true;
    }
    if (_accessToken != null && _accessToken != rejectedToken) return true;
    final refreshToken = storedRefresh ?? _refreshToken;
    if (refreshToken == null) return false;

    for (var attempt = 0; attempt < 2; attempt++) {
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
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        await saveTokens(data['accessToken'] as String, data['refreshToken'] as String);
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
