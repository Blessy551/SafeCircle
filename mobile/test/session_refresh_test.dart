import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A server whose /auth/refresh never answers until [refreshWorks] is set.
class _Server {
  bool refreshWorks = false;
  int refreshCalls = 0;

  late final client = MockClient((req) async {
    if (req.url.path.endsWith('/auth/refresh')) {
      refreshCalls++;
      if (!refreshWorks) return Completer<http.Response>().future; // hangs: a timeout
      return http.Response(jsonEncode({'accessToken': 'new-access', 'refreshToken': 'new-refresh'}), 200);
    }
    final signedIn = req.headers['Authorization'] == 'Bearer new-access';
    return signedIn
        ? http.Response(jsonEncode({'ok': true}), 200)
        : http.Response(jsonEncode({'error': {'code': 'TOKEN_EXPIRED', 'message': 'Expired'}}), 401);
  });
}

void main() {
  test('a delayed refresh cannot restore a signed-out session', () async {
    SharedPreferences.setMockInitialValues({'accessToken': 'old', 'refreshToken': 'refresh'});
    final api = ApiClient();
    await api.loadTokens();
    final started = Completer<void>();
    final response = Completer<http.Response>();
    final client = MockClient((req) async {
      started.complete();
      return response.future;
    });
    await http.runWithClient(() async {
      final pending = api.renewSession('old');
      await started.future;
      await api.clearTokens();
      response.complete(http.Response('{"accessToken":"late","refreshToken":"late"}', 200));
      expect(await pending, isFalse);
      expect(api.isAuthenticated, isFalse);
      expect((await SharedPreferences.getInstance()).getString('accessToken'), isNull);
    }, () => client);
  });

  test('a late 401 cannot replay a write under the next account', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient();
    await api.saveTokens('first', 'refresh');
    var calls = 0;
    final client = MockClient((req) async {
      calls++;
      await api.saveTokens('second', 'new');
      return http.Response('{}', 401);
    });
    await http.runWithClient(() async {
      await expectLater(api.request('POST', '/me/sos'), throwsA(isA<ApiException>()));
      expect(calls, 1);
      expect(api.accessToken, 'second');
    }, () => client);
  });

  test('a refresh that times out twice keeps the user signed in, and the next request recovers', () async {
    SharedPreferences.setMockInitialValues({'accessToken': 'old-access', 'refreshToken': 'old-refresh'});
    final api = ApiClient()..refreshTimeout = const Duration(milliseconds: 50);
    await api.loadTokens();
    var expired = 0;
    final sub = api.sessionExpired.listen((_) => expired++);
    addTearDown(sub.cancel);
    final server = _Server();

    await http.runWithClient(() async {
      await expectLater(api.request('GET', '/me'), throwsA(isA<ApiException>()));
      expect(server.refreshCalls, 2, reason: 'tried twice, both timed out');
      await Future<void>.delayed(Duration.zero); // let a sign-out event arrive, if one was sent
      expect(expired, 0);
      expect(api.isAuthenticated, isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('refreshToken'), 'old-refresh');

      server.refreshWorks = true;
      expect(await api.request('GET', '/me'), {'ok': true});
      expect(expired, 0);
      expect(prefs.getString('refreshToken'), 'new-refresh');
    }, () => server.client);
  });

  test('a refresh the server refuses signs the user out', () async {
    SharedPreferences.setMockInitialValues({'accessToken': 'old-access', 'refreshToken': 'old-refresh'});
    final api = ApiClient();
    await api.loadTokens();
    var expired = 0;
    final sub = api.sessionExpired.listen((_) => expired++);
    addTearDown(sub.cancel);
    final client = MockClient((req) async => http.Response(
          jsonEncode({'error': {'code': 'INVALID_REFRESH', 'message': 'Sign in again'}}),
          401,
        ));

    await http.runWithClient(() async {
      await expectLater(api.request('GET', '/me'), throwsA(isA<ApiException>()));
    }, () => client);
    await Future<void>.delayed(Duration.zero);
    expect(expired, 1);
    expect(api.isAuthenticated, isFalse);
  });
}
