import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// A signed-in phone whose server answers with [answer], or cannot be reached.
class _Api extends ApiClient {
  Map<String, dynamic>? answer;
  ApiException error = ApiException(0, 'NETWORK', 'Offline');
  bool signedIn = true;

  @override
  String? get accountId => signedIn ? 'u1' : null;

  @override
  bool get isAuthenticated => signedIn;

  @override
  Future<void> clearTokens() async => signedIn = false;

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    if (answer case final user?) return {'user': user};
    throw error;
  }
}

void main() {
  void saved(String account) => SharedPreferences.setMockInitialValues({
        'account.profile': jsonEncode({
          'account': account,
          'user': {'name': 'Ananya', 'hasSafePin': true},
        }),
      });

  test('opened without a signal, the saved account stays signed in', () async {
    saved('u1');
    final api = _Api();
    final auth = AuthNotifier(api);
    await auth.init();
    expect(auth.state.authenticated, isTrue);
    expect(auth.state.user?['hasSafePin'], isTrue);

    api.answer = {'name': 'Ananya R'};
    expect(await auth.refreshIfStale(), isTrue);
    expect(auth.state.user?['name'], 'Ananya R');
    await pumpEventQueue();
    expect((await SharedPreferences.getInstance()).getString('account.profile'), contains('Ananya R'));
  });

  test("without a saved profile it still signs in, and never shows someone else's", () async {
    saved('someone-else');
    final auth = AuthNotifier(_Api());
    await auth.init();
    expect(auth.state.authenticated, isTrue);
    expect(auth.state.user, isNull);
    expect(await auth.refreshIfStale(), isFalse);
  });

  test('an account the server no longer has is signed out and forgotten', () async {
    saved('u1');
    final auth = AuthNotifier(_Api()..error = ApiException(404, 'USER_NOT_FOUND', 'Gone'));
    await auth.init();
    await pumpEventQueue();
    expect(auth.state.authenticated, isFalse);
    expect((await SharedPreferences.getInstance()).getString('account.profile'), isNull);
  });
}
