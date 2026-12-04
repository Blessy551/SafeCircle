class AppConfig {
  static const String apiBaseUrl = String.fromEnvironment(
    'SAFECIRCLE_API_URL',
    defaultValue: 'http://10.0.2.2:4000',
  );

  // OSM tiles are for dev and light demo use only.
  static const String osmTileUrl =
      'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
}
