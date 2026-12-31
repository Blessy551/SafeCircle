import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../services/api/api_client.dart';
import '../../services/location/location_service.dart';
import '../../services/outbox/outbox_service.dart';
import '../../services/push/push_service.dart';
import '../../services/shake/shake_service.dart';
import '../../services/sos/sos_recipients_cache.dart';
import '../../services/web/web_bridge.dart';
import '../l10n/app_strings.dart';

final apiClientProvider = Provider<ApiClient>((ref) => ApiClient());

final outboxServiceProvider = Provider<OutboxService>((ref) {
  return OutboxService(ref.watch(apiClientProvider));
});

final locationBatchServiceProvider = Provider<LocationBatchService>((ref) {
  final service = LocationBatchService(ref.watch(outboxServiceProvider));
  ref.onDispose(service.stopTracking);
  return service;
});

/// Live GPS state for the active trip: on/off, current fix, path, last send.
final gpsStateProvider = StreamProvider<GpsState>((ref) async* {
  final svc = ref.watch(locationBatchServiceProvider);
  yield svc.state;
  yield* svc.states;
});

final shakeServiceProvider = Provider<ShakeService>((ref) => ShakeService());

/// True while an SOS countdown or send is running, so a shake cannot start a second one.
final sosInProgressProvider = Provider<ValueNotifier<bool>>((ref) => ValueNotifier(false));

final sosRecipientsCacheProvider = Provider<SosRecipientsCache>(
  (ref) => SosRecipientsCache(ref.watch(apiClientProvider)),
);

final highContrastProvider = StateProvider<bool>((ref) => false);

/// Where the phone navigation pill floats: across the bottom, or upright on the left or right.
enum NavSide { bottom, left, right }

/// A device setting, kept across launches like high contrast.
final navSideProvider = StateProvider<NavSide>((ref) => NavSide.bottom);
final languageProvider = StateProvider<AppLanguage>((ref) => AppLanguage.en);

final stringsProvider = Provider<AppStrings>((ref) {
  return AppStrings(ref.watch(languageProvider));
});

class AuthState {
  final bool loading;
  final bool authenticated;
  final Map<String, dynamic>? user;

  const AuthState({
    this.loading = true,
    this.authenticated = false,
    this.user,
  });

  AuthState copyWith({
    bool? loading,
    bool? authenticated,
    Map<String, dynamic>? user,
  }) {
    return AuthState(
      loading: loading ?? this.loading,
      authenticated: authenticated ?? this.authenticated,
      user: user ?? this.user,
    );
  }
}

class AuthNotifier extends StateNotifier<AuthState> {
  final ApiClient _api;

  AuthNotifier(this._api) : super(const AuthState()) {
    _expiredSub = _api.sessionExpired.listen((_) {
      if (state.authenticated) state = const AuthState(loading: false, authenticated: false);
    });
    addListener(_saveProfile, fireImmediately: false);
  }

  late final StreamSubscription<void> _expiredSub;

  @override
  void dispose() {
    _expiredSub.cancel();
    super.dispose();
  }

  static const _profileKey = 'account.profile';
  Map<String, dynamic>? _savedUser;

  /// The profile on screen was read from the phone, or is missing, because the server could not be
  /// asked yet.
  bool _stale = false;

  /// Signs in from what is saved on the phone. Opening the app without a signal must still reach
  /// SOS, so nothing but a refusal by the server signs anyone out.
  Future<void> init() async {
    if (!_api.isAuthenticated) await _api.loadTokens();
    if (!_api.isAuthenticated) {
      state = const AuthState(loading: false, authenticated: false);
      return;
    }
    _stale = true;
    final user = await _savedProfile();
    if (user != null) {
      state = AuthState(loading: false, authenticated: true, user: user);
      unawaited(refreshIfStale());
      return;
    }
    await refreshIfStale();
    // Without an answer the session is still there, only the name and settings are missing.
    if (state.loading) state = AuthState(loading: false, authenticated: _api.isAuthenticated);
  }

  /// Fetches the profile if the server has not been reached since the app started. True when
  /// nothing is left to fetch.
  Future<bool> refreshIfStale() async {
    if (!_stale) return true;
    try {
      final res = await _api.request('GET', '/me', timeout: const Duration(seconds: 12));
      if (!mounted || !_stale) return true;
      _stale = false;
      state = AuthState(loading: false, authenticated: true, user: res['user'] as Map<String, dynamic>);
      return true;
    } catch (error) {
      debugPrint('Could not load the account: ${error.runtimeType}');
      if (!mounted) return true;
      if (error is ApiException && error.code == 'USER_NOT_FOUND') await logout();
      return !_stale || !_api.isAuthenticated;
    }
  }

  Future<Map<String, dynamic>?> _savedProfile() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = jsonDecode(prefs.getString(_profileKey) ?? 'null');
      if (saved is Map && saved['account'] == _api.accountId && saved['user'] is Map) {
        return Map<String, dynamic>.from(saved['user'] as Map);
      }
    } catch (e) {
      debugPrint('Could not read the saved account: $e');
    }
    return null;
  }

  /// Keeps the profile on the phone for the next start, and removes it on sign-out.
  Future<void> _saveProfile(AuthState next) async {
    if (next.loading || (next.authenticated && identical(next.user, _savedUser))) return;
    _savedUser = next.user;
    final account = _api.accountId;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!next.authenticated) {
        await prefs.remove(_profileKey);
      } else if (next.user != null && account != null) {
        await prefs.setString(_profileKey, jsonEncode({'account': account, 'user': next.user}));
      }
    } catch (e) {
      debugPrint('Could not save the account: $e');
    }
  }

  Future<void> login(String email, String password) async {
    await _signIn('/auth/login', {'email': email, 'password': password});
  }

  /// Checks the emailed code and signs in.
  Future<void> verifyEmail(String email, String password, String code) async {
    await _signIn('/auth/verify-email', {'email': email, 'password': password, 'code': code});
  }

  /// Returns the code itself only from a local development server with no email service.
  Future<String?> resendCode(String email, String password) async {
    final res = await _api.request('POST', '/auth/resend-code', body: {'email': email, 'password': password}, auth: false);
    return res['devCode'] as String?;
  }

  /// Emails a code for choosing a new password. The server does not say whether the address has
  /// an account. Returns the code itself only from a local development server with no email service.
  Future<String?> forgotPassword(String email) async {
    final res = await _api.request('POST', '/auth/forgot-password', body: {'email': email}, auth: false);
    return res['devCode'] as String?;
  }

  /// Sets the new password with the emailed code, and signs in.
  Future<void> resetPassword(String email, String code, String password) async {
    await _signIn('/auth/reset-password', {'email': email, 'code': code, 'password': password});
  }

  Future<void> _signIn(String path, Map<String, dynamic> body) async {
    final res = await _api.request('POST', path, body: body, auth: false);
    await _api.saveTokens(
      res['accessToken'] as String,
      res['refreshToken'] as String,
    );
    _stale = false;
    state = AuthState(
      loading: false,
      authenticated: true,
      user: res['user'] as Map<String, dynamic>,
    );
  }

  /// Creates the account. The server emails a code; [verifyEmail] then signs in.
  /// Returns the code itself only from a local development server with no email service.
  Future<String?> register(String name, String email, String phone, String password) async {
    final res = await _api.request(
      'POST',
      '/auth/register',
      body: {
        'name': name,
        'email': email,
        'phone': phone,
        'password': password,
      },
      auth: false,
    );
    return res['devCode'] as String?;
  }

  /// Saves profile changes. The answer holds the new profile, so nothing is fetched again.
  Future<void> updateMe(Map<String, dynamic> changes) async {
    final res = await _api.request('PUT', '/me', body: changes);
    state = state.copyWith(user: res['user'] as Map<String, dynamic>);
  }

  /// Emails a code for choosing a new safe PIN. Returns the code itself only from a local
  /// development server with no email service.
  Future<String?> forgotPin(String password) async {
    final res = await _api.request('POST', '/me/pin/forgot', body: {'password': password});
    return res['devCode'] as String?;
  }

  Future<void> resetPin(String password, String code, String safePin) async {
    final res = await _api.request('POST', '/me/pin/reset', body: {'password': password, 'code': code, 'safePin': safePin});
    state = state.copyWith(user: res['user'] as Map<String, dynamic>);
  }

  Future<void> refreshMe() async {
    final res = await _api.request('GET', '/me');
    state = state.copyWith(user: res['user'] as Map<String, dynamic>);
  }

  Future<void> logout() async {
    _stale = false;
    await _api.clearTokens();
    state = const AuthState(loading: false, authenticated: false);
  }
}

final authProvider = StateNotifierProvider<AuthNotifier, AuthState>((ref) {
  return AuthNotifier(ref.watch(apiClientProvider));
});

/// The user chose to sign out: nothing unsent stays on the phone. Callers warn first when
/// [OutboxService.hasPendingSos] is true.
Future<void> signOutAndClearDevice(WidgetRef ref) async {
  // First, while the session still works. Never waited for, so it cannot hold up signing out.
  ref.read(pushServiceProvider)?.forgetOnServer();
  await ref.read(outboxServiceProvider).clear();
  await ref.read(authProvider.notifier).logout();
}

final activeTripProvider = StateProvider<Map<String, dynamic>?>((ref) => null);
final shakeSensitivityProvider = StateProvider<double>((ref) => 2.7);

/// True when the browser lets us read motion sensors. iOS Safari needs a tap
/// in Settings first; other platforms are allowed from the start.
final motionPermissionProvider =
    StateProvider<bool>((ref) => !WebBridge.motionPermissionRequired);

/// Set when the server reports `checkin_due`; drives the in-page banner.
final checkinDueProvider = StateProvider<bool>((ref) => false);

/// The server refused "Not yet" because this trip already used both of its extensions.
final extensionsUsedUpProvider = StateProvider<bool>((ref) => false);
