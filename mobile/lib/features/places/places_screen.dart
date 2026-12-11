import 'dart:async';
import 'package:flutter/foundation.dart';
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
import '../../core/widgets/map_credit.dart';
import '../../services/location/position_within.dart';
import 'nearby_places_cache.dart';

class PlacesScreen extends ConsumerStatefulWidget {
  const PlacesScreen({super.key});

  @override
  ConsumerState<PlacesScreen> createState() => _PlacesScreenState();
}

class _PlacesScreenState extends ConsumerState<PlacesScreen> {
  /// Moving this far from where the list was fetched brings a fresh list.
  static const double _refetchAfterMeters = 250;
  /// A failed background refresh is not tried again sooner than this.
  static const Duration _refreshBackoff = Duration(seconds: 30);
  static const Duration _requestTimeout = Duration(seconds: 20);
  static const List<String> _types = ['police', 'hospital', 'shop'];

  String _type = 'police';
  bool _mapMode = false;
  bool _loading = true;
  String? _error;
  LatLng _center = const LatLng(12.9716, 77.5946);
  List<Map<String, dynamic>> _places = [];

  /// Where the list on screen was fetched.
  LatLng? _fetchedAt;
  final MotionTracker _motion = MotionTracker();
  StreamSubscription<Position>? _positionSub;
  Timer? _stillTimer;
  bool _refreshing = false;
  DateTime? _lastRefreshTry;

  NearbyPlacesCache get _cache => ref.read(nearbyPlacesCacheProvider);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _positionSub?.cancel();
    _stillTimer?.cancel();
    super.dispose();
  }

  /// Bumped on every load, so a slow answer for an older filter is dropped.
  int _loadId = 0;

  /// Shows the list for the selected type: from the cache when it was fetched near
  /// here, otherwise from the server. [force] skips the cache (the Retry button).
  Future<void> _load({bool force = false}) async {
    final id = ++_loadId;
    setState(() {
      _loading = true;
      _error = null;
      _places = [];
    });
    try {
      final pos = await _currentPosition();
      if (!mounted || id != _loadId) return;
      _center = pos;
      _watchMovement();

      if (!force) {
        final kept = await _cache.lookup(_type, _center, DateTime.now());
        if (!mounted || id != _loadId) return;
        if (kept != null) {
          _fetchedAt = kept.origin;
          setState(() => _places = withDistancesFrom(_center, kept.places));
          return;
        }
      }

      final places = await _fetch(_type, _center);
      if (!mounted || id != _loadId) return;
      setState(() => _places = withDistancesFrom(_center, places));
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

  /// Asks the server for [type] around [at]. The answer is kept for this app run, and
  /// saved on the device too when the person has been staying put.
  Future<List<Map<String, dynamic>>> _fetch(String type, LatLng at) async {
    final res = await ref.read(apiClientProvider).request(
          'GET',
          '/places/nearby?lat=${at.latitude}&lng=${at.longitude}&type=$type&radius=2000',
          timeout: _requestTimeout,
        );
    final places = List<Map<String, dynamic>>.from(res['places'] as List);
    final entry = CachedNearby(origin: at, savedAt: DateTime.now(), places: places);
    if (_motion.isStill) {
      await _cache.save(type, entry);
    } else {
      _cache.remember(type, entry);
    }
    if (type == _type) _fetchedAt = at;
    return places;
  }

  /// Follows the person while the screen is open, so the list keeps up with a walk.
  void _watchMovement() {
    if (_positionSub != null) return;
    try {
      _positionSub = Geolocator.getPositionStream(
        locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, distanceFilter: 20),
      ).listen(
        (p) {
          _fixAt = DateTime.now();
          _onPosition(LatLng(p.latitude, p.longitude));
        },
        onError: (Object e) => debugPrint('Places location updates stopped: $e'),
      );
    } catch (e) {
      debugPrint('Places location updates unavailable: $e');
      return;
    }
    // A phone that stays put sends few or no new fixes, so check for that on a timer.
    _stillTimer = Timer.periodic(const Duration(seconds: 15), (_) => _onPosition(_center));
  }

  void _onPosition(LatLng pos) {
    if (!mounted) return;
    final nowStill = _motion.update(pos, DateTime.now());
    if (pos != _center) {
      _center = pos;
      if (_places.isNotEmpty) setState(() => _places = withDistancesFrom(pos, _places));
    }
    final fetchedAt = _fetchedAt;
    if (!_loading && _error == null && fetchedAt != null && metersBetween(fetchedAt, pos) > _refetchAfterMeters) {
      unawaited(_refresh());
    }
    if (nowStill) unawaited(_saveAllTypesHere());
  }

  /// On the move: swaps in the list for the new spot without hiding the current one.
  Future<void> _refresh() async {
    final last = _lastRefreshTry;
    if (_refreshing || (last != null && DateTime.now().difference(last) < _refreshBackoff)) return;
    _refreshing = true;
    _lastRefreshTry = DateTime.now();
    final id = _loadId;
    final type = _type;
    try {
      final places = await _fetch(type, _center);
      if (!mounted || id != _loadId || type != _type) return;
      setState(() => _places = withDistancesFrom(_center, places));
    } catch (e) {
      debugPrint('Refreshing nearby places failed, keeping the current list: $e');
    } finally {
      _refreshing = false;
    }
  }

  /// Staying put for about two minutes: saves this spot's lists for all three types on
  /// the device, so switching filters or coming back here needs no network.
  Future<void> _saveAllTypesHere() async {
    final at = _center;
    for (final type in _types) {
      if (!mounted || !_motion.isStill) return;
      try {
        final kept = await _cache.lookup(type, at, DateTime.now());
        if (kept != null) {
          await _cache.save(type, kept);
        } else {
          await _fetch(type, at);
        }
      } catch (e) {
        debugPrint('Could not save nearby $type places: $e');
      }
    }
  }

  /// When the location updates last gave a real fix. While that is recent, a filter
  /// switch reuses it instead of asking the browser again.
  DateTime? _fixAt;

  /// The person's position, as fast as it can be had: the location updates this screen
  /// already follows, then the live trip, then one fix capped at 10 seconds. Without a
  /// real location the results would be for the wrong city, so each failure gets its
  /// own message.
  Future<LatLng> _currentPosition() async {
    final fixAt = _fixAt;
    if (fixAt != null && DateTime.now().difference(fixAt) < const Duration(minutes: 2)) return _center;

    final live = ref.read(locationBatchServiceProvider).state.position;
    if (live != null && DateTime.now().difference(live.timestamp).inMinutes < 5) {
      return LatLng(live.latitude, live.longitude);
    }

    const blocked = 'Location access is blocked. Allow location for this site in your browser settings '
        '(the icon next to the address bar), then tap Retry.';
    if (kIsWeb) {
      // On the web, asking for permission is itself a full location fix with no time
      // limit, so skip it: the fix below shows the browser prompt when one is needed.
      if (await Geolocator.checkPermission() == LocationPermission.deniedForever) throw Exception(blocked);
    } else {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw Exception('Location is turned off on this device. Turn it on, then tap Retry.');
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        throw Exception(blocked);
      }
      final last = await _lastKnown();
      if (last != null && DateTime.now().difference(last.timestamp).inMinutes < 10) {
        return LatLng(last.latitude, last.longitude);
      }
    }

    try {
      final pos = await positionWithin(const Duration(seconds: 10));
      return LatLng(pos.latitude, pos.longitude);
    } on PermissionDeniedException {
      throw Exception(blocked);
    } catch (e) {
      debugPrint('Places location fix failed: $e');
      final last = await _lastKnown();
      if (last != null) return LatLng(last.latitude, last.longitude);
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
                                OutlinedButton(onPressed: () => _load(force: true), child: const Text('Retry')),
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
                                    OutlinedButton(onPressed: () => _load(force: true), child: const Text('Retry')),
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
                                const MapCredit(),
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

  static String _typeLabel(String? type) => switch (type) {
        'police' => 'Police station',
        'hospital' => 'Hospital',
        'shop' => 'Shop',
        _ => 'Place',
      };

  Widget _placeCard(Map<String, dynamic> p, AppStrings s, bool highContrast) {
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
          Text('${_typeLabel(p['type'] as String?)} | Distance: $dist m'),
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
