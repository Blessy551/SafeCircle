import 'package:flutter/foundation.dart';

class AppConfig {
  /// Set with --dart-define=SAFECIRCLE_API_URL=https://api.example.com
  static const String _apiBaseUrlOverride = String.fromEnvironment('SAFECIRCLE_API_URL');

  static String get apiBaseUrl {
    if (_apiBaseUrlOverride.isNotEmpty) return _apiBaseUrlOverride;
    return kIsWeb ? 'http://localhost:4000' : 'http://10.0.2.2:4000';
  }

  // OSM tiles are for dev and light demo use only.
  static const String osmTileUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
}
