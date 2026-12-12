import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<ApiException> _failure(MockClient client) async {
  SharedPreferences.setMockInitialValues({});
  final api = ApiClient();
  try {
    await http.runWithClient(() => api.request('GET', '/me', auth: false), () => client);
  } on ApiException catch (e) {
    return e;
  }
  fail('expected an ApiException');
}

void main() {
  test('no connection gives a sentence, not a ClientException', () async {
    final e = await _failure(MockClient((_) => throw http.ClientException('Failed to fetch')));
    expect(e.code, 'NETWORK');
    expect(e.message, contains('Could not reach SafeCircle'));
  });

  test('an HTML error page from the proxy gives a sentence, not a FormatException', () async {
    final e = await _failure(MockClient((_) async => http.Response('<html>502 Bad Gateway</html>', 502)));
    expect(e.code, 'BAD_RESPONSE');
    expect(e.statusCode, 502);
  });

  test('a JSON body that is not an object is refused cleanly', () async {
    final e = await _failure(MockClient((_) async => http.Response('[1, 2]', 200)));
    expect(e.code, 'BAD_RESPONSE');
  });
}
