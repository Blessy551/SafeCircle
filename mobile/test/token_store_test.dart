import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/api/token_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('tokens an older build left in SharedPreferences move to secure storage once', () async {
    SharedPreferences.setMockInitialValues({accessTokenKey: 'old-a', refreshTokenKey: 'old-r'});
    FlutterSecureStorage.setMockInitialValues({});
    final api = ApiClient(tokenStore: SecureTokenStore());
    await api.loadTokens();
    expect(api.isAuthenticated, isTrue);
    expect(api.accessToken, 'old-a');

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(accessTokenKey), isNull);
    expect(prefs.getString(refreshTokenKey), isNull);
    const secure = FlutterSecureStorage();
    expect(await secure.read(key: accessTokenKey), 'old-a');
    expect(await secure.read(key: refreshTokenKey), 'old-r');

    // A second start reads from secure storage.
    final again = ApiClient(tokenStore: SecureTokenStore());
    await again.loadTokens();
    expect(again.accessToken, 'old-a');
  });

  test('new tokens go to secure storage only, and sign-out clears both places', () async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    final api = ApiClient(tokenStore: SecureTokenStore());
    await api.saveTokens('a', 'r');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getKeys(), isEmpty);
    const secure = FlutterSecureStorage();
    expect(await secure.read(key: refreshTokenKey), 'r');

    await prefs.setString(accessTokenKey, 'stray');
    await api.clearTokens();
    expect(await secure.read(key: accessTokenKey), isNull);
    expect(prefs.getString(accessTokenKey), isNull);
    final fresh = ApiClient(tokenStore: SecureTokenStore());
    await fresh.loadTokens();
    expect(fresh.isAuthenticated, isFalse);
  });

  test('the web keeps SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient(tokenStore: PrefsTokenStore());
    await api.saveTokens('a', 'r');
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(accessTokenKey), 'a');
  });
}
