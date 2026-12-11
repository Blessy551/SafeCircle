import 'package:flutter/foundation.dart';
import 'package:hive_flutter/hive_flutter.dart';
import '../api/api_client.dart';

/// The phones an SOS reaches (GET /me/sos-recipients), kept on the phone so the offline SMS
/// fallback has numbers without signal. Refreshed after sign-in, after any circle change and
/// once a day; cleared on sign-out.
class SosRecipientsCache {
  static const _boxName = 'safecircle_sos_recipients';
  static const maxAge = Duration(days: 1);

  final ApiClient _api;
  List<String> _phones = const [];
  DateTime? _fetchedAt;
  Box<dynamic>? _box;

  SosRecipientsCache(this._api);

  /// Opens the store and reads what was saved, so an SOS right after an offline app start still
  /// has numbers. Called once from main() after Hive is set up (by the outbox).
  Future<void> init() async {
    _box = await Hive.openBox<dynamic>(_boxName);
    _phones = List<String>.from((_box!.get('phones') as List?) ?? const []);
    _fetchedAt = DateTime.tryParse(_box!.get('fetchedAt') as String? ?? '');
  }

  List<String> get phones => _phones;

  bool get isStale => _fetchedAt == null || DateTime.now().difference(_fetchedAt!) > maxAge;

  Future<List<String>> refresh() async {
    try {
      final res = await _api.request('GET', '/me/sos-recipients');
      _phones = List<String>.from((res['phones'] as List?) ?? const []);
      _fetchedAt = DateTime.now();
      await _box?.putAll({'phones': _phones, 'fetchedAt': _fetchedAt!.toIso8601String()});
    } catch (e) {
      // Offline: keep the last list. It is better than none for an SMS.
      debugPrint('Could not refresh SOS phones: $e');
    }
    return _phones;
  }

  Future<void> refreshIfStale() async {
    if (isStale) await refresh();
  }

  Future<void> clear() async {
    _phones = const [];
    _fetchedAt = null;
    try {
      await _box?.clear();
    } catch (e) {
      debugPrint('Could not clear cached SOS phones: $e');
    }
  }
}
