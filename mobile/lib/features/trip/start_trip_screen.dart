import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/config/app_config.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/sos_button.dart';
import '../../services/foreground/foreground_service.dart';

class StartTripScreen extends ConsumerStatefulWidget {
  const StartTripScreen({super.key});

  @override
  ConsumerState<StartTripScreen> createState() => _StartTripScreenState();
}

class _StartTripScreenState extends ConsumerState<StartTripScreen> {
  final _labelCtrl = TextEditingController(text: 'Campus');
  LatLng _dest = const LatLng(12.9716, 77.5946);
  LatLng? _origin;
  int _etaMinutes = 30;
  List<Map<String, dynamic>> _circles = [];
  String? _selectedCircleId;
  List<Map<String, dynamic>> _contacts = [];
  String? _buddyId;
  bool _loading = true;
  bool _starting = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    try {
      final api = ref.read(apiClientProvider);
      final res = await api.request('GET', '/circles');
      final circles = List<Map<String, dynamic>>.from(res['circles'] as List);
      setState(() {
        _circles = circles;
        if (circles.isNotEmpty) {
          _selectedCircleId = circles.first['_id'] as String;
        }
      });
      if (_selectedCircleId != null) {
        await _loadContacts(_selectedCircleId!);
      }
      try {
        final pos = await Geolocator.getCurrentPosition();
        if (mounted) {
          setState(() {
            _origin = LatLng(pos.latitude, pos.longitude);
            _dest = LatLng(pos.latitude + 0.005, pos.longitude + 0.005);
          });
        }
      } catch (_) {
        // Location permission or GPS unavailable; keep default center
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _loadContacts(String circleId) async {
    final api = ref.read(apiClientProvider);
    final res = await api.request('GET', '/circles/$circleId/contacts');
    if (mounted) {
      setState(() {
        _contacts = List<Map<String, dynamic>>.from(res['contacts'] as List);
        _buddyId = null;
      });
    }
  }

  Future<void> _startTrip() async {
    if (_selectedCircleId == null) {
      setState(() => _error = 'Create a circle and add at least one contact first.');
      return;
    }
    setState(() {
      _starting = true;
      _error = null;
    });

    try {
      final api = ref.read(apiClientProvider);
      final eta = DateTime.now().toUtc().add(Duration(minutes: _etaMinutes)).toIso8601String();
      final res = await api.request('POST', '/trips', body: {
        'circleId': _selectedCircleId,
        if (_buddyId != null) 'buddyContactId': _buddyId,
        if (_origin != null)
          'origin': {'lat': _origin!.latitude, 'lng': _origin!.longitude},
        'destination': {
          'lat': _dest.latitude,
          'lng': _dest.longitude,
          'label': _labelCtrl.text.trim().isEmpty ? 'Destination' : _labelCtrl.text.trim(),
        },
        'expectedArrival': eta,
      });

      final trip = res['trip'] as Map<String, dynamic>;
      final shareLinks = List<Map<String, dynamic>>.from(res['shareLinks'] as List);
      final tripState = {
        ...trip,
        'shareLinks': shareLinks,
        'contacts': _contacts,
      };
      ref.read(activeTripProvider.notifier).state = tripState;

      await ref.read(locationBatchServiceProvider).startTracking(trip['_id'] as String);
      await ForegroundTripService.start(_labelCtrl.text.trim());

      if (mounted) context.go('/live-trip');
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  @override
  void dispose() {
    _labelCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final highContrast = ref.watch(highContrastProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Start trip')),
      floatingActionButton: SosButton(onPressed: () => context.push('/sos-countdown')),
      floatingActionButtonLocation: FloatingActionButtonLocation.centerFloat,
      body: SafeArea(
        child: _loading
            ? const Center(child: CircularProgressIndicator())
            : SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 120),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_error != null) ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: AppTheme.cardDecoration(
                          highContrast: highContrast,
                          color: AppTokens.butter,
                        ),
                        child: Text(_error!, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                      const SizedBox(height: 12),
                    ],
                    const Text(
                      'Tap the map to set your destination',
                      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 220,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: AppTokens.deepBrown, width: 2),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: FlutterMap(
                        options: MapOptions(
                          initialCenter: _dest,
                          initialZoom: 15,
                          onTap: (_, point) => setState(() => _dest = point),
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: AppConfig.osmTileUrl,
                            userAgentPackageName: 'com.safecircle.app',
                          ),
                          MarkerLayer(
                            markers: [
                              Marker(
                                point: _dest,
                                width: 40,
                                height: 40,
                                child: const Icon(
                                  LucideIcons.mapPin,
                                  color: AppTokens.forest,
                                  size: 32,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: _labelCtrl,
                      decoration: const InputDecoration(labelText: 'Destination name'),
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<int>(
                      value: _etaMinutes,
                      decoration: const InputDecoration(labelText: 'Expected arrival'),
                      items: const [
                        DropdownMenuItem(value: 15, child: Text('In 15 minutes')),
                        DropdownMenuItem(value: 30, child: Text('In 30 minutes')),
                        DropdownMenuItem(value: 45, child: Text('In 45 minutes')),
                        DropdownMenuItem(value: 60, child: Text('In 1 hour')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _etaMinutes = v);
                      },
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String>(
                      value: _selectedCircleId,
                      decoration: const InputDecoration(labelText: 'Circle to notify'),
                      items: _circles
                          .map((c) => DropdownMenuItem<String>(
                                value: c['_id'] as String,
                                child: Text(c['name'] as String),
                              ))
                          .toList(),
                      onChanged: (id) {
                        if (id != null) {
                          setState(() => _selectedCircleId = id);
                          _loadContacts(id);
                        }
                      },
                    ),
                    const SizedBox(height: 14),
                    DropdownButtonFormField<String?>(
                      value: _buddyId,
                      decoration: const InputDecoration(labelText: 'Optional buddy (nudged first)'),
                      items: [
                        const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('No buddy selected'),
                        ),
                        ..._contacts.map((c) => DropdownMenuItem<String?>(
                              value: c['_id'] as String,
                              child: Text(c['name'] as String),
                            )),
                      ],
                      onChanged: (id) => setState(() => _buddyId = id),
                    ),
                    const SizedBox(height: 20),
                    ElevatedButton.icon(
                      onPressed: _starting ? null : _startTrip,
                      icon: const Icon(LucideIcons.navigation),
                      label: Text(_starting ? 'Starting trip...' : 'Start trip'),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}
