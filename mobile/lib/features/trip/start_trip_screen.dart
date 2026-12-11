import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/time/ist.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/config/app_config.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/map_credit.dart';
import '../../core/widgets/circle_widgets.dart';
import '../../services/api/api_client.dart';
import '../../services/foreground/foreground_service.dart';
import '../settings/pin_setup_screen.dart';
import '../../services/location/position_within.dart';
import 'travel_mode.dart';

const _etaPresets = [15, 30, 45, 60];

/// Used until there is a travel estimate.
const _fallbackEta = 30;

typedef _Route = ({int meters, int minutes, List<LatLng> path});

/// Everyone else in the user's family groups, by name, each once.
List<String> familyNames(List<Map<String, dynamic>> groups) {
  final names = <String, String>{};
  for (final g in groups) {
    for (final m in List<Map<String, dynamic>>.from(g['members'] as List)) {
      if (m['isYou'] == true) continue;
      names[m['userId'] as String] = m['name'] as String;
    }
  }
  return names.values.toList();
}
const _noteMax = 280;

/// Arrival for an IST clock time picked today (in IST); if it already passed, tomorrow.
/// Returns a UTC moment, whatever the device's time zone.
DateTime arrivalFor(TimeOfDay time, DateTime now) {
  final today = toIst(now);
  var at = fromIstWallClock(today.year, today.month, today.day, time.hour, time.minute);
  if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
  return at;
}

class StartTripScreen extends ConsumerStatefulWidget {
  const StartTripScreen({super.key});

  @override
  ConsumerState<StartTripScreen> createState() => _StartTripScreenState();
}

class _StartTripScreenState extends ConsumerState<StartTripScreen> {
  final _formKey = GlobalKey<FormState>();
  final _labelCtrl = TextEditingController();
  final _noteCtrl = TextEditingController();
  /// Map centre until we know where the person is.
  static const _fallbackCentre = LatLng(12.9716, 77.5946);
  LatLng? _dest;
  LatLng? _origin;
  List<Map<String, dynamic>> _suggestions = [];
  bool _searching = false;
  String? _searchNote;
  Timer? _searchDebounce;
  int _searchSeq = 0;
  /// True while the label text came from search or the map, not from typing.
  bool _labelFromMap = false;
  /// Routes to the current destination by router profile, so switching modes asks only once each.
  final Map<String, _Route> _routes = {};
  bool _routeFailed = false;
  /// Null until the user picked one, now or on an earlier trip, or the distance is known.
  TravelMode? _mode;
  TravelMode? _pickedMode;
  /// The time chip the user tapped. Null: use the travel estimate.
  int? _etaMinutes;
  TimeOfDay? _customTime;
  List<Map<String, dynamic>> _circles = [];
  String? _selectedCircleId;
  List<Map<String, dynamic>> _contacts = [];
  /// Names of people in the user's family groups. They follow every trip, circle or not.
  List<String> _family = [];
  String? _buddyId;
  bool _loading = true;
  bool _loadingContacts = false;
  bool _starting = false;
  bool _submitted = false;
  String? _error;
  final _mapController = MapController();

  @override
  void initState() {
    super.initState();
    _init();
  }

  String? get _userId => ref.read(authProvider).user?['id'] as String?;

  _Route? get _route => _routes[_mode?.profile];

  Future<void> _init() async {
    final userId = _userId;
    if (userId != null) _pickedMode ??= await TravelModeStore.load(userId);
    if (!mounted) return;
    try {
      final api = ref.read(apiClientProvider);
      final results = await Future.wait([api.request('GET', '/circles'), api.request('GET', '/family/groups')]);
      final circles = List<Map<String, dynamic>>.from(results[0]['circles'] as List);
      final family = familyNames(List<Map<String, dynamic>>.from(results[1]['groups'] as List));
      if (!mounted) return;
      setState(() {
        _circles = circles;
        _family = family;
        if (circles.isNotEmpty) _selectedCircleId = circles.first['_id'] as String;
      });
      if (_selectedCircleId != null) await _loadContacts(_selectedCircleId!);
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loading = false);
    }
    try {
      final live = ref.read(locationBatchServiceProvider).state.position;
      final pos = live != null && DateTime.now().difference(live.timestamp).inMinutes < 2
          ? live
          : await _precisePosition();
      if (!mounted) return;
      setState(() => _origin = LatLng(pos.latitude, pos.longitude));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _dest == null) _mapController.move(_origin!, 15);
      });
      // The destination was picked before we knew where the person is.
      if (_dest != null) unawaited(_updateRoute());
    } catch (_) {
      // No location permission or GPS; the map keeps its default centre and the
      // trip starts without an origin, which the server accepts.
    }
  }

  /// A fresh high-accuracy fix, or a rougher one if that takes too long, as it can indoors.
  Future<Position> _precisePosition() async {
    const limit = Duration(seconds: 8);
    try {
      return await positionWithin(limit, accuracy: LocationAccuracy.high, maxAge: Duration.zero);
    } on TimeoutException {
      if (!mounted) rethrow;
      return positionWithin(limit);
    }
  }

  void _onLabelChanged(String text) {
    _labelFromMap = false;
    _searchDebounce?.cancel();
    final q = text.trim();
    if (q.length < 2) {
      setState(() {
        _suggestions = [];
        _searchNote = null;
        _searching = false;
      });
      return;
    }
    setState(() => _searching = true);
    _searchDebounce = Timer(const Duration(milliseconds: 350), () => _search(q));
  }

  Future<void> _search(String q) async {
    final seq = ++_searchSeq;
    final near = _origin ?? _dest;
    try {
      final res = await ref.read(apiClientProvider).request(
            'GET',
            '/places/search?q=${Uri.encodeQueryComponent(q)}'
                '${near != null ? '&lat=${near.latitude}&lng=${near.longitude}' : ''}',
            timeout: const Duration(seconds: 8),
          );
      if (!mounted || seq != _searchSeq) return;
      final results = List<Map<String, dynamic>>.from(res['results'] as List);
      setState(() {
        _suggestions = results;
        _searchNote = results.isEmpty ? 'No places found. Try another name, or tap the map.' : null;
      });
    } catch (_) {
      if (mounted && seq == _searchSeq) {
        setState(() {
          _suggestions = [];
          _searchNote = 'Search is not answering right now. Tap the map to place the pin.';
        });
      }
    } finally {
      if (mounted && seq == _searchSeq) setState(() => _searching = false);
    }
  }

  void _pickSuggestion(Map<String, dynamic> place) {
    _searchSeq++;
    FocusScope.of(context).unfocus();
    final point = LatLng((place['lat'] as num).toDouble(), (place['lng'] as num).toDouble());
    _labelCtrl.text = place['name'] as String;
    _labelFromMap = true;
    setState(() {
      _suggestions = [];
      _searchNote = null;
      _searching = false;
    });
    _setDestination(point);
  }

  Future<void> _onMapTap(LatLng point) async {
    _setDestination(point);
    // Name the pin, unless the person typed a name of their own.
    if (_labelCtrl.text.trim().isNotEmpty && !_labelFromMap) return;
    try {
      final res = await ref.read(apiClientProvider).request(
            'GET',
            '/places/reverse?lat=${point.latitude}&lng=${point.longitude}',
            timeout: const Duration(seconds: 6),
          );
      final place = res['place'] as Map<String, dynamic>?;
      if (!mounted || _dest != point || place == null) return;
      if (_labelCtrl.text.trim().isEmpty || _labelFromMap) {
        _labelCtrl.text = place['name'] as String;
        _labelFromMap = true;
      }
    } catch (_) {
      // The pin is placed either way; the person can type a name.
    }
  }

  void _setDestination(LatLng point) {
    setState(() {
      _dest = point;
      _routes.clear();
      _mode = _pickedMode;
    });
    _fitMap();
    unawaited(_updateRoute());
  }

  void _pickMode(TravelMode mode) {
    setState(() => _mode = _pickedMode = mode);
    final userId = _userId;
    if (userId != null) unawaited(TravelModeStore.save(userId, mode));
    unawaited(_updateRoute());
  }

  void _fitMap() {
    final dest = _dest;
    if (dest == null) return;
    if (_origin == null) {
      _mapController.move(dest, 16);
      return;
    }
    _mapController.fitCamera(
      CameraFit.coordinates(
        coordinates: [_origin!, dest, ...?_route?.path],
        padding: const EdgeInsets.all(56),
        maxZoom: 17,
      ),
    );
  }

  /// Finds the route for the chosen mode. Without one, the walking distance decides the mode.
  Future<void> _updateRoute() async {
    final dest = _dest;
    if (dest == null || _origin == null) return;
    setState(() => _routeFailed = false);
    try {
      if (_mode == null) {
        final walk = await _loadRoute(dest, TravelMode.walk.profile);
        if (!mounted || _dest != dest) return;
        setState(() => _mode ??= defaultTravelMode(walk.meters));
      }
      await _loadRoute(dest, _mode!.profile);
      if (mounted && _dest == dest) _fitMap();
    } catch (_) {
      // The trip works with just the pin; the card says there is no estimate.
      if (mounted && _dest == dest) setState(() => _routeFailed = true);
    }
  }

  Future<_Route> _loadRoute(LatLng dest, String profile) async {
    final known = _routes[profile];
    if (known != null) return known;
    final from = _origin!;
    final res = await ref.read(apiClientProvider).request(
          'GET',
          '/places/route?fromLat=${from.latitude}&fromLng=${from.longitude}'
              '&toLat=${dest.latitude}&toLng=${dest.longitude}&profile=$profile',
          timeout: const Duration(seconds: 8),
        );
    final route = (
      meters: (res['distanceMeters'] as num).toInt(),
      minutes: (res['durationMinutes'] as num).toInt(),
      path: [
        for (final p in res['path'] as List)
          LatLng(((p as Map)['lat'] as num).toDouble(), (p['lng'] as num).toDouble()),
      ],
    );
    if (mounted && _dest == dest) setState(() => _routes[profile] = route);
    return route;
  }

  Future<void> _loadContacts(String circleId) async {
    setState(() => _loadingContacts = true);
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/circles/$circleId/contacts');
      if (!mounted) return;
      setState(() {
        _contacts = List<Map<String, dynamic>>.from(res['contacts'] as List);
        _buddyId = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _loadingContacts = false);
    }
  }

  /// Opens the family screen, then picks up any family joined there.
  Future<void> _openFamily() async {
    await context.push('/family');
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/family/groups');
      if (mounted) setState(() => _family = familyNames(List<Map<String, dynamic>>.from(res['groups'] as List)));
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    }
  }

  DateTime get _arrival {
    final now = DateTime.now();
    if (_customTime != null) return arrivalFor(_customTime!, now);
    final route = _route;
    if (_etaMinutes == null && route != null) return defaultArrival(now, _mode!.minutesFor(route.minutes));
    return now.add(Duration(minutes: _etaMinutes ?? _fallbackEta));
  }

  String? get _etaError {
    final left = _arrival.difference(DateTime.now());
    if (left.inMinutes < 5) return 'Pick a time at least 5 minutes from now.';
    if (left > const Duration(hours: 24)) return 'Pick a time within the next 24 hours.';
    return null;
  }

  String? get _circleError {
    if (_family.isNotEmpty) return null;
    if (_selectedCircleId == null) return 'Create a circle or join a family so someone can follow your trip.';
    if (!_loadingContacts && _contacts.isEmpty) return 'Add at least one person to this circle first.';
    return null;
  }

  Future<void> _pickTime() async {
    // The picker shows IST wall-clock time.
    final soon = toIst(DateTime.now().add(const Duration(minutes: 30)));
    final initial = TimeOfDay(hour: soon.hour, minute: soon.minute);
    final picked = await showTimePicker(
      context: context,
      initialTime: _customTime ?? initial,
      helpText: 'Expected arrival time (IST)',
    );
    if (picked != null) {
      setState(() {
        _customTime = picked;
        _etaMinutes = null;
      });
    }
  }

  Future<void> _startTrip() async {
    setState(() {
      _submitted = true;
      _error = null;
    });
    final fieldsOk = _formKey.currentState!.validate();
    if (!fieldsOk || _dest == null || _etaError != null || _circleError != null) return;

    // A trip needs a safe PIN first.
    final hasPin = (ref.read(authProvider).user?['hasSafePin'] as bool?) ?? false;
    if (!hasPin) return _setUpPins();

    setState(() => _starting = true);
    try {
      try {
        await _postTrip();
      } on ApiException catch (e) {
        if (e.code != 'PIN_REQUIRED') rethrow;
        // The profile on this device was out of date.
        if (mounted) await _setUpPins();
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  /// Explains and sets the PINs, then comes back to this form with everything still filled in.
  /// The user starts the trip themselves, since the arrival time may need another look.
  Future<void> _setUpPins() async {
    final saved = await PinSetupScreen.open(context);
    if (!saved || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('PINs saved. Check your trip, then start it.')),
    );
  }

  Future<void> _postTrip() async {
    final label = _labelCtrl.text.trim();
    final note = _noteCtrl.text.trim();
    final res = await ref.read(apiClientProvider).request('POST', '/trips', body: {
      'circleId': _selectedCircleId,
      if (_buddyId != null) 'buddyContactId': _buddyId,
      if (_origin != null) 'origin': {'lat': _origin!.latitude, 'lng': _origin!.longitude},
      'destination': {'lat': _dest!.latitude, 'lng': _dest!.longitude, 'label': label},
      'expectedArrival': _arrival.toUtc().toIso8601String(),
      if (_mode != null) 'travelMode': _mode!.id,
      if (note.isNotEmpty) 'note': note,
    });

    final trip = res['trip'] as Map<String, dynamic>;
    ref.read(activeTripProvider.notifier).state = {
      ...trip,
      'shareLinks': List<Map<String, dynamic>>.from(res['shareLinks'] as List),
      'contacts': _contacts,
    };

    // GPS tracking starts in TripRuntime as soon as the trip is active.
    await ForegroundTripService.start(label);
    if (mounted) context.go('/live-trip');
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _labelCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(stringsProvider);
    if (_loading) return const Center(child: CircularProgressIndicator());

    final size = context.screenSize;
    final startButton = ElevatedButton.icon(
      style: ElevatedButton.styleFrom(
        minimumSize: const Size.fromHeight(60),
        textStyle: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
      ),
      onPressed: _starting ? null : _startTrip,
      icon: _starting
          ? const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2.5, color: AppTokens.ink),
            )
          : const Icon(LucideIcons.navigation),
      label: Text(_starting ? 'Starting trip...' : s.startTrip),
    );
    final error = _error == null
        ? null
        : _ErrorNotice(
            text: _error!,
            onRetry: _circles.isEmpty
                ? () {
                    setState(() {
                      _loading = true;
                      _error = null;
                    });
                    _init();
                  }
                : null,
          );
    const gap = SizedBox(height: 14);

    final Widget body;
    if (size == ScreenSize.mobile) {
      // Phones: the map runs edge to edge and takes half the screen, the form follows.
      body = ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SizedBox(height: MediaQuery.sizeOf(context).height * 0.5, child: _destinationMap(framed: false)),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null) ...[error, gap],
                _destinationCard(withMap: false),
                gap,
                _etaCard(),
                gap,
                _circleCard(),
                gap,
                _noteCard(),
                const SizedBox(height: 20),
                startButton,
              ],
            ),
          ),
        ],
      );
    } else {
      // Tablet and desktop: where on the left, when / who / note on the right.
      body = ListView(
        padding: const EdgeInsets.fromLTRB(24, 20, 24, 140),
        children: [
          PageWidth(
            maxWidth: 1100,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (error != null) ...[error, gap],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _destinationCard(withMap: true)),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [_etaCard(), gap, _circleCard(), gap, _noteCard(), const SizedBox(height: 20), startButton],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      );
    }

    return Form(
      key: _formKey,
      autovalidateMode: _submitted ? AutovalidateMode.onUserInteraction : AutovalidateMode.disabled,
      child: body,
    );
  }

  Widget _destinationMap({required bool framed}) {
    final dest = _dest;
    return Semantics(
      label: 'Map. Tap to place the destination pin.',
      child: Container(
        decoration: framed
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppTokens.line, width: 1.5),
              )
            : null,
        clipBehavior: framed ? Clip.antiAlias : Clip.none,
        child: FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: dest ?? _origin ?? _fallbackCentre,
            initialZoom: 15,
            onTap: (_, point) => _onMapTap(point),
          ),
          children: [
            TileLayer(urlTemplate: AppConfig.osmTileUrl, userAgentPackageName: 'com.safecircle.app'),
            if (_route case final route? when route.path.length > 1)
              PolylineLayer(
                polylines: [Polyline(points: route.path, strokeWidth: 6, color: AppTokens.navy)],
              ),
            MarkerLayer(
              markers: [
                if (_origin != null)
                  Marker(
                    point: _origin!,
                    width: 26,
                    height: 26,
                    child: Container(
                      decoration: BoxDecoration(
                        color: AppTokens.accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppTokens.navy, width: 4),
                      ),
                    ),
                  ),
                if (dest != null)
                  Marker(
                    point: dest,
                    width: 44,
                    height: 44,
                    alignment: Alignment.topCenter,
                    child: const Icon(LucideIcons.mapPin, color: AppTokens.navy, size: 40),
                  ),
              ],
            ),
            if (_origin != null)
              Align(
                alignment: Alignment.bottomRight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 12, 12, MapCredit.clearance),
                  child: Material(
                    color: AppTokens.surface,
                    elevation: 2,
                    borderRadius: BorderRadius.circular(22),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(22),
                      onTap: () => _dest == null ? _mapController.move(_origin!, 16) : _fitMap(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(LucideIcons.locateFixed, size: 18, color: AppTokens.navy),
                            const SizedBox(width: 6),
                            Text(
                              _dest == null ? 'My location' : 'Show route',
                              style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.navy),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            const MapCredit(),
          ],
        ),
      ),
    );
  }

  /// The estimate, or why there is none. Null while we do not know where the person is.
  String? get _routeStatus {
    final route = _route;
    if (route != null) return estimateText(_mode!, meters: route.meters, routeMinutes: route.minutes);
    if (_origin == null) return null;
    return _routeFailed ? 'No travel time found. Set your arrival time yourself.' : 'Finding the travel time...';
  }

  Widget _destinationCard({required bool withMap}) {
    return _FormCard(
      title: 'Where are you going?',
      children: [
        TextFormField(
          controller: _labelCtrl,
          onChanged: _onLabelChanged,
          textInputAction: TextInputAction.search,
          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
          decoration: const InputDecoration(
            labelText: 'Search destination',
            hintText: 'Library, station, a street or an address',
            prefixIcon: Padding(
              padding: EdgeInsets.only(left: 14, right: 10),
              child: Icon(LucideIcons.search, size: 26, color: AppTokens.navy),
            ),
            contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: 22),
          ),
          validator: (v) {
            final text = v?.trim() ?? '';
            if (text.isEmpty) return 'Enter where you are going.';
            if (text.length > 200) return 'Keep the destination under 200 characters.';
            return null;
          },
        ),
        if (_searching)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: Text('Searching...', style: TextStyle(fontSize: 14)),
          ),
        if (_searchNote != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_searchNote!, style: const TextStyle(fontSize: 14)),
          ),
        if (_suggestions.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(top: 8),
            decoration: BoxDecoration(
              color: AppTokens.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppTokens.line),
            ),
            child: Column(
              children: [
                for (final place in _suggestions)
                  ListTile(
                    leading: const Icon(LucideIcons.mapPin, color: AppTokens.navy),
                    title: Text(place['name'] as String, style: const TextStyle(fontWeight: FontWeight.w700)),
                    subtitle: (place['detail'] as String? ?? '').isEmpty ? null : Text(place['detail'] as String),
                    onTap: () => _pickSuggestion(place),
                  ),
              ],
            ),
          ),
        if (withMap) ...[
          const SizedBox(height: 14),
          SizedBox(height: 360, child: _destinationMap(framed: true)),
        ],
        const SizedBox(height: 8),
        if (_dest != null) ...[
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final m in TravelMode.values)
                _EtaChip(label: m.label, icon: m.icon, selected: _mode == m, onTap: () => _pickMode(m)),
            ],
          ),
          if (_routeStatus case final status?)
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: Semantics(
                liveRegion: true,
                child: Text(status, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
            ),
        ],
        if (_submitted && _dest == null)
          const _FieldError(text: 'Pick a place from the search, or tap the map to drop the pin.')
        else
          Text(
            _dest == null
                ? 'Search above, or tap the map to drop the pin.'
                : withMap
                    ? 'Tap the map to move the pin.'
                    : 'Tap the map above to move the pin.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 14),
          ),
      ],
    );
  }

  Widget _etaCard() {
    final arrival = _arrival;
    final error = _submitted ? _etaError : null;
    return _FormCard(
      title: 'When will you get there?',
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(color: AppTokens.mint, borderRadius: BorderRadius.circular(18)),
          child: Row(
            children: [
              const Icon(LucideIcons.clock, color: AppTokens.navy, size: 28),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Expected arrival',
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppTokens.navy)),
                    Text(
                      formatIst(arrival),
                      style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w800, color: AppTokens.ink, height: 1.2),
                    ),
                    if (_customTime == null && _etaMinutes == null && _route != null)
                      const Text('Travel time plus 10 minutes to spare',
                          style: TextStyle(fontSize: 14, color: AppTokens.navy)),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final m in _etaPresets)
              _EtaChip(
                label: m == 60 ? '1 hour' : '$m min',
                selected: _customTime == null && (_etaMinutes ?? (_route == null ? _fallbackEta : null)) == m,
                onTap: () => setState(() {
                  _etaMinutes = m;
                  _customTime = null;
                }),
              ),
            _EtaChip(
              label: _customTime == null ? 'Pick a time' : 'At ${_customTime!.format(context)} IST',
              icon: LucideIcons.calendarClock,
              selected: _customTime != null,
              onTap: _pickTime,
            ),
          ],
        ),
        if (error != null) _FieldError(text: error),
      ],
    );
  }

  Widget _circleCard() {
    final error = _submitted ? _circleError : null;
    return _FormCard(
      title: 'Who follows this trip?',
      trailing: _selectedCircleId == null && _family.isEmpty
          ? null
          : WatchingBadge(count: _contacts.length + _family.length),
      children: [
        if (_circles.isNotEmpty)
          DropdownButtonFormField<String>(
            value: _selectedCircleId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Circle to notify'),
            items: [
              for (final c in _circles)
                DropdownMenuItem<String>(value: c['_id'] as String, child: Text(c['name'] as String)),
            ],
            onChanged: (id) {
              if (id == null) return;
              setState(() => _selectedCircleId = id);
              _loadContacts(id);
            },
          ),
        if (_loadingContacts)
          const Padding(padding: EdgeInsets.only(top: 14), child: LinearProgressIndicator())
        else if (_contacts.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final c in _contacts) ContactPill(contact: c, selected: c['_id'] == _buddyId)],
          ),
          const SizedBox(height: 14),
          DropdownButtonFormField<String?>(
            value: _buddyId,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Buddy (optional, nudged first)'),
            items: [
              const DropdownMenuItem<String?>(value: null, child: Text('No buddy')),
              for (final c in _contacts)
                DropdownMenuItem<String?>(value: c['_id'] as String, child: Text(c['name'] as String)),
            ],
            onChanged: (id) => setState(() => _buddyId = id),
          ),
        ],
        if (_family.isNotEmpty) ...[
          const SizedBox(height: 14),
          const Text('Family', style: TextStyle(fontWeight: FontWeight.w800, color: AppTokens.navy)),
          const SizedBox(height: 4),
          const Text('They see this trip in the app and are alerted if you need help.'),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [for (final name in _family) ContactPill(contact: {'name': name, 'role': 'watcher'})],
          ),
        ],
        if (error != null) ...[
          _FieldError(text: error),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => context.go('/circle'),
                icon: const Icon(LucideIcons.userPlus),
                label: const Text('Go to my circle'),
              ),
              OutlinedButton.icon(
                onPressed: _openFamily,
                icon: const Icon(LucideIcons.house),
                label: const Text('Join a family'),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _noteCard() {
    return _FormCard(
      title: 'Trip note',
      subtitle: 'Optional. Anything that helps your circle, like the bus you are taking.',
      children: [
        TextFormField(
          controller: _noteCtrl,
          minLines: 2,
          maxLines: 4,
          maxLength: _noteMax,
          decoration: const InputDecoration(
            labelText: 'Note for your circle',
            hintText: 'Taking the 7:10 bus, wearing a blue jacket',
            alignLabelWithHint: true,
          ),
          validator: (v) =>
              (v?.trim().length ?? 0) > _noteMax ? 'Keep the note under $_noteMax characters.' : null,
        ),
      ],
    );
  }
}

class _FormCard extends ConsumerWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final List<Widget> children;

  const _FormCard({required this.title, required this.children, this.subtitle, this.trailing});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [Text(title, style: t.titleLarge), if (trailing != null) trailing!],
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 4),
            Text(subtitle!, style: t.bodyMedium?.copyWith(fontSize: 15)),
          ],
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

class _EtaChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;

  const _EtaChip({required this.label, required this.selected, required this.onTap, this.icon});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? AppTokens.navy : AppTokens.surface,
        shape: StadiumBorder(side: BorderSide(color: selected ? AppTokens.navy : AppTokens.line, width: 1.5)),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52, minWidth: 88),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 18, color: selected ? Colors.white : AppTokens.navy),
                    const SizedBox(width: 8),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: selected ? Colors.white : AppTokens.ink,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FieldError extends StatelessWidget {
  final String text;

  const _FieldError({required this.text});

  @override
  Widget build(BuildContext context) {
    const color = AppTokens.ink;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Semantics(
        liveRegion: true,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(LucideIcons.circleAlert, size: 18, color: color),
            const SizedBox(width: 6),
            Expanded(child: Text(text, style: const TextStyle(color: color, fontWeight: FontWeight.w700, fontSize: 15))),
          ],
        ),
      ),
    );
  }
}

class _ErrorNotice extends StatelessWidget {
  final String text;
  final VoidCallback? onRetry;

  const _ErrorNotice({required this.text, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: AppTheme.cardDecoration(color: AppTokens.accentSoft),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(LucideIcons.circleAlert, color: AppTokens.ink),
                const SizedBox(width: 10),
                Expanded(child: Text(text, style: const TextStyle(fontWeight: FontWeight.w700, color: AppTokens.ink))),
              ],
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(onPressed: onRetry, icon: const Icon(LucideIcons.rotateCcw), label: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}
