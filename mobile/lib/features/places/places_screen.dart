import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../core/config/app_config.dart';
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

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
      _places = [];
    });
    try {
      // Without a real location the results would be for the wrong city, so say so.
      try {
        // Reuse the live trip fix when it is fresh; a street-level fix is enough here.
        final live = ref.read(locationBatchServiceProvider).state.position;
        final pos = live != null && DateTime.now().difference(live.timestamp).inMinutes < 5
            ? live
            : await Geolocator.getCurrentPosition(
                locationSettings: const LocationSettings(
                  accuracy: LocationAccuracy.medium,
                  timeLimit: Duration(seconds: 6),
                ),
              ).catchError((Object _) async {
                final last = await Geolocator.getLastKnownPosition();
                if (last == null) throw Exception('no fix');
                return last;
              });
        _center = LatLng(pos.latitude, pos.longitude);
      } catch (_) {
        throw Exception(
          'Location is needed to find places near you. Allow location access in the browser '
          '(the icon next to the address bar), then tap Retry.',
        );
      }

      final api = ref.read(apiClientProvider);
      final res = await api.request(
        'GET',
        '/places/nearby?lat=${_center.latitude}&lng=${_center.longitude}&type=$_type&radius=2000',
      );
      if (!mounted) return;
      setState(() {
        _places = List<Map<String, dynamic>>.from(res['places'] as List);
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _navigateTo(double lat, double lng, String name) async {
    final uri = Uri.parse('geo:$lat,$lng?q=$lat,$lng(${Uri.encodeComponent(name)})');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      final webUri = Uri.parse('https://www.openstreetmap.org/directions?to=$lat,$lng');
      await launchUrl(webUri, mode: LaunchMode.externalApplication);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    final highContrast = ref.watch(highContrastProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Safe places')),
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
                          : ListView.builder(
                              padding: const EdgeInsets.all(12),
                              itemCount: _places.length,
                              itemBuilder: (ctx, i) {
                                final p = _places[i];
                                final hoursListed = p['hoursListed'] == true;
                                final hoursText = hoursListed
                                    ? (p['openingHours'] as String)
                                    : s.hoursNotListed;
                                final dist = p['distanceMeters'] as int? ?? 0;

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 12),
                                  padding: const EdgeInsets.all(16),
                                  decoration: AppTheme.cardDecoration(highContrast: highContrast),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        p['name'] as String,
                                        style: Theme.of(context).textTheme.titleLarge,
                                      ),
                                      const SizedBox(height: 4),
                                      Text('Distance: $dist m | $hoursText'),
                                      const SizedBox(height: 10),
                                      ElevatedButton.icon(
                                        onPressed: () => _navigateTo(
                                          (p['lat'] as num).toDouble(),
                                          (p['lng'] as num).toDouble(),
                                          p['name'] as String,
                                        ),
                                        icon: const Icon(LucideIcons.navigation),
                                        label: Text(s.navigate),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
    );
  }
}
