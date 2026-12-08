import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/app_config.dart';
import '../../core/l10n/app_strings.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';

class PlacesScreen extends ConsumerStatefulWidget {
  const PlacesScreen({super.key});

  @override
  ConsumerState<PlacesScreen> createState() => _PlacesScreenState();
}

class _PlacesScreenState extends ConsumerState<PlacesScreen> {
  String _type = 'police';
  bool _mapMode = false;
  bool _loading = true;
  String? _error;
  LatLng _center = const LatLng(12.9716, 77.5946);
  List<Map<String, dynamic>> _places = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  /// Bumped on every load, so a slow answer for an older filter is dropped.
  int _loadId = 0;

  Future<void> _load() async {
    final id = ++_loadId;
    setState(() {
      _loading = true;
      _error = null;
      _places = [];
    });
    try {
      final pos = await _currentPosition();
      if (!mounted || id != _loadId) return;
      _center = LatLng(pos.latitude, pos.longitude);

      final api = ref.read(apiClientProvider);
      final path = '/places/nearby?lat=${_center.latitude}&lng=${_center.longitude}&type=$_type&radius=2000';
      Map<String, dynamic> res;
      try {
        // Usually under 2 seconds. A first lookup for a new area can be slow on the map
        // servers, so allow for that and quietly try once more before showing Retry.
        res = await api.request('GET', path, timeout: const Duration(seconds: 30));
      } catch (e) {
        debugPrint('Places lookup slow or failed, trying again: $e');
        if (!mounted || id != _loadId) return;
        res = await api.request('GET', path, timeout: const Duration(seconds: 30));
      }
      if (!mounted || id != _loadId) return;
      setState(() => _places = List<Map<String, dynamic>>.from(res['places'] as List));
    } on http.ClientException catch (e) {
      debugPrint('Places request failed: $e');
      if (mounted && id == _loadId) {
        setState(() => _error = 'Could not reach SafeCircle. Check your connection, then tap Retry.');
      }
    } catch (e) {
      if (mounted && id == _loadId) {
        setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
      }
    } finally {
      if (mounted && id == _loadId) setState(() => _loading = false);
    }
  }

  /// A fresh live-trip fix if there is one, otherwise asks the device. Without a
  /// real location the results would be for the wrong city, so each failure
  /// gets its own message.
  Future<Position> _currentPosition() async {
    final live = ref.read(locationBatchServiceProvider).state.position;
    if (live != null && DateTime.now().difference(live.timestamp).inMinutes < 5) return live;

    if (!await Geolocator.isLocationServiceEnabled()) {
      throw Exception('Location is turned off on this device. Turn it on, then tap Retry.');
    }
    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
      throw Exception(
        'Location access is blocked. Allow location for this site in your browser settings '
        '(the icon next to the address bar), then tap Retry.',
      );
    }

    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 10),
        ),
      );
    } catch (e) {
      debugPrint('Places location fix failed: $e');
      final last = await _lastKnown();
      if (last != null) return last;
      throw Exception('Could not find your location in time. Check that location is on, then tap Retry.');
    }
  }

  /// Not supported on web, where it throws; treat that as no saved fix.
  Future<Position?> _lastKnown() async {
    try {
      return await Geolocator.getLastKnownPosition();
    } catch (e) {
      debugPrint('No last known position: $e');
      return null;
    }
  }

  /// Opens walking directions in Google Maps. On phones the link opens the Maps app; on a
  /// laptop it opens a route in the browser. A `geo:` link is not used because browsers
  /// report it as launchable and then do nothing.
  Future<void> _navigateTo(double lat, double lng) async {
    final uri = Uri.https('www.google.com', '/maps/dir/', {
      'api': '1',
      'destination': '$lat,$lng',
      'travelmode': 'walking',
    });
    final opened = await launchUrl(uri, mode: LaunchMode.externalApplication);
    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not open directions. Check that a browser or maps app is installed.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final highContrast = ref.watch(highContrastProvider);

    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      for (final opt in const [
                        ('police', 'Police'),
                        ('hospital', 'Hospitals'),
                        ('shop', 'Open shops'),
                      ])
                        ChoiceChip(
                          label: Text(opt.$2),
                          selected: _type == opt.$1,
                          selectedColor: AppTokens.mintDeep,
                          onSelected: (_) {
                            setState(() => _type = opt.$1);
                            _load();
                          },
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => setState(() => _mapMode = false),
                          icon: const Icon(LucideIcons.list),
                          label: const Text('List view'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => setState(() => _mapMode = true),
                          icon: const Icon(LucideIcons.map),
                          label: const Text('Map view'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_error!, textAlign: TextAlign.center),
                                const SizedBox(height: 12),
                                OutlinedButton(onPressed: _load, child: const Text('Retry')),
                              ],
                            ),
                          ),
                        )
                      : _places.isEmpty
                          ? Center(
                              child: Padding(
                                padding: const EdgeInsets.all(24),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Text(
                                      'No places found within 5 km. OpenStreetMap may not '
                                      'have this area mapped yet.',
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 12),
                                    OutlinedButton(onPressed: _load, child: const Text('Retry')),
                                  ],
                                ),
                              ),
                            )
                      : _mapMode
                          ? FlutterMap(
                              options: MapOptions(initialCenter: _center, initialZoom: 14),
                              children: [
                                TileLayer(
                                  urlTemplate: AppConfig.osmTileUrl,
                                  userAgentPackageName: 'com.safecircle.app',
                                ),
                                MarkerLayer(
                                  markers: _places
                                      .map((p) => Marker(
                                            point: LatLng(
                                              (p['lat'] as num).toDouble(),
                                              (p['lng'] as num).toDouble(),
                                            ),
                                            width: 40,
                                            height: 40,
                                            child: Semantics(
                                              label: p['name'] as String,
                                              child: const Icon(
                                                LucideIcons.mapPin,
                                                color: AppTokens.navy,
                                                size: 30,
                                              ),
                                            ),
                                          ))
                                      .toList(),
                                ),
                              ],
                            )
                          : LayoutBuilder(
                              builder: (context, box) {
                                // One column on phones, two from tablet width up.
                                final cols = box.maxWidth >= 600 ? 2 : 1;
                                final cardWidth = (box.maxWidth - 24 - 12 * (cols - 1)) / cols;
                                return ListView(
                                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 24),
                                  children: [
                                    Wrap(
                                      spacing: 12,
                                      runSpacing: 12,
                                      children: [
                                        for (final p in _places)
                                          SizedBox(width: cardWidth, child: _placeCard(p, s, highContrast)),
                                      ],
                                    ),
                                  ],
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeCard(Map<String, dynamic> p, AppStrings s, bool highContrast) {
    final hoursText = p['hoursListed'] == true ? (p['openingHours'] as String) : s.hoursNotListed;
    final dist = p['distanceMeters'] as int? ?? 0;
    final lat = (p['lat'] as num?)?.toDouble();
    final lng = (p['lng'] as num?)?.toDouble();
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: AppTheme.cardDecoration(highContrast: highContrast),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(p['name'] as String, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Distance: $dist m | $hoursText'),
          const SizedBox(height: 10),
          ElevatedButton.icon(
            // No coordinates means no route, so the button is disabled rather than broken.
            onPressed: lat != null && lng != null ? () => _navigateTo(lat, lng) : null,
            icon: const Icon(LucideIcons.navigation),
            label: Text(s.navigate),
          ),
        ],
      ),
    );
  }
}
