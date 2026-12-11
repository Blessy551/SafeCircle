import 'package:flutter/foundation.dart' show debugPrint;
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'is_android_stub.dart' if (dart.library.io) 'is_android_io.dart';

const accessTokenKey = 'accessToken';
const refreshTokenKey = 'refreshToken';

/// Where the sign-in tokens live: the Android Keystore on Android, SharedPreferences on the web.
abstract class TokenStore {
  Future<(String?, String?)> read();
  Future<void> write(String access, String refresh);
  Future<void> clear();

  factory TokenStore.forPlatform() => runningOnAndroid ? SecureTokenStore() : PrefsTokenStore();
}

class PrefsTokenStore implements TokenStore {
  /// Reloads first: another browser tab may have rotated the tokens.
  @override
  Future<(String?, String?)> read() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    return (prefs.getString(accessTokenKey), prefs.getString(refreshTokenKey));
  }

  @override
  Future<void> write(String access, String refresh) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(accessTokenKey, access);
    await prefs.setString(refreshTokenKey, refresh);
  }

  @override
  Future<void> clear() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(accessTokenKey);
    await prefs.remove(refreshTokenKey);
  }
}

class SecureTokenStore implements TokenStore {
  SecureTokenStore([FlutterSecureStorage? storage]) : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;

  /// Reads the tokens. Tokens an older build left in SharedPreferences are moved here once,
  /// then removed from SharedPreferences, so the user stays signed in after the update.
  @override
  Future<(String?, String?)> read() async {
    final prefs = await SharedPreferences.getInstance();
    final oldAccess = prefs.getString(accessTokenKey);
    final oldRefresh = prefs.getString(refreshTokenKey);
    if (oldAccess != null && oldRefresh != null) {
      try {
        await write(oldAccess, oldRefresh);
        await prefs.remove(accessTokenKey);
        await prefs.remove(refreshTokenKey);
        return (oldAccess, oldRefresh);
      } catch (e) {
        // Keep the old copy, so the user stays signed in; the next start tries again.
        debugPrint('Moving tokens to secure storage failed: $e');
        return (oldAccess, oldRefresh);
      }
    }
    return (await _storage.read(key: accessTokenKey), await _storage.read(key: refreshTokenKey));
  }

  @override
  Future<void> write(String access, String refresh) async {
    await _storage.write(key: accessTokenKey, value: access);
    await _storage.write(key: refreshTokenKey, value: refresh);
  }

  @override
  Future<void> clear() async {
    await _storage.delete(key: accessTokenKey);
    await _storage.delete(key: refreshTokenKey);
    // An unmigrated copy must not sign the user back in.
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(accessTokenKey);
    await prefs.remove(refreshTokenKey);
  }
}
