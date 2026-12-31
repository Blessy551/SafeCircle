import 'dart:async';
import 'package:flutter/material.dart';
import '../../core/time/ist.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:latlong2/latlong.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/widgets/route_map.dart';
import '../../core/layout/breakpoints.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/page_header.dart';
import '../../core/widgets/map_credit.dart';
import '../../services/api/api_client.dart';
import '../../services/permissions/trip_permissions.dart';
import '../settings/pin_setup_screen.dart';
import '../../services/location/position_within.dart';
import 'travel_mode.dart';
import 'trip_circle_picker.dart';
import 'trip_permission_flow.dart';
import '../../core/widgets/nav_pill_room.dart';

const _etaPresets = [15, 30, 45, 60];

/// Used until there is a travel estimate.
const _fallbackEta = 30;

typedef _Route = ({int meters, int minutes, List<LatLng> path});

const _noteMax = 280;

/// The settings that already have a sensible value, so they stay closed until wanted.
enum _Detail { arrival, sharing, note }

/// Arrival for an IST clock time picked today (in IST); if it already passed, tomorrow.
/// Returns a UTC moment, whatever the device's time zone.
DateTime arrivalFor(TimeOfDay time, DateTime now) {
  final today = toIst(now);
  var at = fromIstWallClock(today.year, today.month, today.day, time.hour, time.minute);
  if (!at.isAfter(now)) at = at.add(const Duration(days: 1));
  return at;
}

class StartTripScreen extends ConsumerStatefulWidget {
  /// A place picked on Home: label, lat and lng.
  final Map<String, dynamic>? destination;

  /// Opens the form with "Start without a destination" already chosen.
  final bool noDestination;

  /// The route extra for [noDestination].
  static const withoutDestination = 'without-destination';

  const StartTripScreen({super.key, this.destination, this.noDestination = false});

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
  /// The person chose to start without a destination. The arrival time is then optional.
  late bool _noDestination = widget.noDestination;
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
  Set<String> _selectedCircles = {};
  String? _buddyId;
  bool _loading = true;
  bool _starting = false;
  bool _submitted = false;
  String? _error;
  _Detail? _openDetail;
  final _mapController = MapController();

  @override
  void initState() {
    super.initState();
    if (widget.destination case {'label': final String label, 'lat': final num lat, 'lng': final num lng}) {
      _labelCtrl.text = label;
      _labelFromMap = true;
      _dest = LatLng(lat.toDouble(), lng.toDouble());
      _mode = _pickedMode;
    }
    _init();
  }

  String? get _userId => ref.read(authProvider).user?['id'] as String?;

  _Route? get _route => _routes[_mode?.profile];

  Future<void> _init() async {
    final userId = _userId;
    if (userId != null) _pickedMode ??= await TravelModeStore.load(userId);
    if (!mounted) return;
    _mode ??= _pickedMode;
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/circles');
      final circles = List<Map<String, dynamic>>.from(res['circles'] as List);
      final selected = await loadDefaultCircles(userId, [for (final c in circles) c['id'] as String]);
      if (!mounted) return;
      setState(() {
        _circles = circles;
        _selectedCircles = selected;
      });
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

  void _startWithoutDestination() {
    // Anything still being typed or searched belongs to the choice just dropped.
    _searchDebounce?.cancel();
    _searchSeq++;
    FocusScope.of(context).unfocus();
    _labelCtrl.clear();
    _labelFromMap = false;
    setState(() {
      _noDestination = true;
      _dest = null;
      _routes.clear();
      _routeFailed = false;
      _suggestions = [];
      _searchNote = null;
      _searching = false;
      _submitted = false;
    });
    if (_origin != null) _mapController.move(_origin!, 15);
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

  /// Null only on a trip without a destination, when the person set no time.
  DateTime? get _arrival {
    if (_noDestination && _customTime == null && _etaMinutes == null) return null;
    final now = DateTime.now();
    if (_customTime != null) return arrivalFor(_customTime!, now);
    final route = _route;
    if (_etaMinutes == null && route != null) return defaultArrival(now, _mode!.minutesFor(route.minutes));
    return now.add(Duration(minutes: _etaMinutes ?? _fallbackEta));
  }

  String? get _etaError {
    final arrival = _arrival;
    if (arrival == null) return null;
    final left = arrival.difference(DateTime.now());
    if (left.inMinutes < 5) return 'Pick a time at least 5 minutes from now.';
    if (left > const Duration(hours: 24)) return 'Pick a time within the next 24 hours.';
    return null;
  }

  String? get _circleError => circleSelectionError(_circles, _selectedCircles);

  /// Phones for the SMS the SOS screen offers when there is no internet: everyone an SOS reaches.
  Future<List<Map<String, dynamic>>> _sosPhones() async {
    final phones = await ref.read(sosRecipientsCacheProvider).refresh();
    return [for (final p in phones) {'phone': p}];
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
    if (_starting) return;
    if (ref.read(activeTripProvider) != null) {
      context.go('/home');
      return;
    }
    setState(() {
      _submitted = true;
      _error = null;
    });
    final fieldsOk = _formKey.currentState!.validate();
    // Open whatever needs fixing, so its message is on screen.
    final fix = _etaError != null ? _Detail.arrival : (_circleError != null ? _Detail.sharing : null);
    if (fix != null) setState(() => _openDetail = fix);
    if (!fieldsOk || (_dest == null && !_noDestination) || _etaError != null || _circleError != null) return;

    // A trip needs a safe PIN first.
    final hasPin = (ref.read(authProvider).user?['hasSafePin'] as bool?) ?? false;
    if (!hasPin) return _setUpPins();

    // Android: location (and, the first time, notifications and battery) before the trip exists.
    final gateway = ref.read(permissionGatewayProvider);
    if (gateway != null) {
      bool allowed;
      try {
        allowed = await runTripPermissionFlow(context, gateway);
      } catch (e) {
        debugPrint('Trip permission check failed: $e');
        allowed = false;
      }
      if (!allowed) {
        if (mounted) setState(() => _error = 'A trip needs your location. Allow it, then start the trip again.');
        return;
      }
    }
    if (!mounted) return;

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
    final dest = _dest;
    final arrival = _arrival;
    final res = await ref.read(apiClientProvider).request('POST', '/trips', body: {
      'circleIds': _selectedCircles.toList(),
      if (_buddyId != null) 'buddyUserId': _buddyId,
      if (_origin != null) 'origin': {'lat': _origin!.latitude, 'lng': _origin!.longitude},
      if (dest != null) 'destination': {'lat': dest.latitude, 'lng': dest.longitude, 'label': label},
      if (arrival != null) 'expectedArrival': arrival.toUtc().toIso8601String(),
      // Without a destination the mode is not asked, so a remembered one would be a guess.
      if (dest != null && _mode != null) 'travelMode': _mode!.id,
      if (note.isNotEmpty) 'note': note,
    });

    final trip = res['trip'] as Map<String, dynamic>;
    unawaited(saveTripCircles(_userId, _selectedCircles));
    ref.read(activeTripProvider.notifier).state = {
      ...trip,
      'shareLinks': List<Map<String, dynamic>>.from(res['shareLinks'] as List),
      'contacts': await _sosPhones(),
    };

    // GPS tracking and the Android foreground service start in TripRuntime once the trip is active.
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
    final startButton = FilledButton(
      style: FilledButton.styleFrom(
        backgroundColor: AppTokens.navy,
        foregroundColor: Colors.white,
        minimumSize: const Size.fromHeight(60),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: AppFonts.heading(const TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
      ),
      onPressed: _starting ? null : _startTrip,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Flexible(child: Text(_starting ? 'Starting trip...' : s.startTrip, overflow: TextOverflow.ellipsis)),
          const SizedBox(width: 10),
          _starting
              ? const SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white),
                )
              : const Icon(LucideIcons.arrowRight, size: 20),
        ],
      ),
    );
    const intro = IntroCard(
      eyebrow: 'Trip planner',
      title: 'Plan a trip',
      body: 'Choose where you’re going, or start without a destination, and pick who should follow.',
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
      body = Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
              children: roomForPill([
                if (error != null) ...[error, gap],
                _destinationCard(withMap: false),
                gap,
                SizedBox(
                  height: MediaQuery.sizeOf(context).height * 0.19,
                  child: _destinationMap(framed: true),
                ),
                gap,
                _detailsCard(),
              ]),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child: MakeRoomForPill(child: startButton),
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
                intro,
                gap,
                if (error != null) ...[error, gap],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: _destinationCard(withMap: true)),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [_detailsCard(), const SizedBox(height: 20), startButton],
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
      label: _noDestination ? 'Map of where you are.' : 'Map. Tap to place the destination pin.',
      child: Container(
        decoration: framed
            ? BoxDecoration(
                borderRadius: BorderRadius.circular(AppTokens.cardRadius),
                boxShadow: const [BoxShadow(color: AppTokens.shadow, offset: Offset(0, 8), blurRadius: 24)],
              )
            : null,
        clipBehavior: framed ? Clip.antiAlias : Clip.none,
        child: FlutterMap(
          mapController: _mapController,
          options: MapOptions(
            initialCenter: dest ?? _origin ?? _fallbackCentre,
            initialZoom: 15,
            onTap: _noDestination ? null : (_, point) => _onMapTap(point),
          ),
          children: [
            const StreetTiles(),
            if (_route case final route? when route.path.length > 1)
              PolylineLayer(
                polylines: [Polyline(points: route.path, strokeWidth: 6, color: AppTokens.navy)],
              ),
            MarkerLayer(
              markers: [
                if (_origin != null)
                  Marker(
                    point: _origin!,
                    width: MapBadge.personSize,
                    height: MapBadge.personSize,
                    child: const MapBadge(),
                  ),
                if (dest != null)
                  Marker(
                    point: dest,
                    width: 36,
                    height: 36,
                    child: const MapBadge(destination: true),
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
    // Phones get tighter controls, so the arrival time and sharing show under the map.
    final phone = !withMap;
    if (_noDestination) {
      return _FormCard(
        padding: phone ? 14 : 20,
        title: 'No destination',
        children: [
          Text(
            'Your circle gets a message and can follow you live until you end the trip. '
            'If you stay in one place for 20 minutes, we ask if you are safe. '
            'Add an arrival time below if you also want us to check that you arrived.',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 15),
          ),
          if (withMap) ...[
            const SizedBox(height: 14),
            SizedBox(height: 360, child: _destinationMap(framed: true)),
          ],
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => setState(() => _noDestination = false),
            icon: const Icon(LucideIcons.mapPin, size: 18),
            label: const Text('Choose a destination instead'),
          ),
        ],
      );
    }
    return _FormCard(
      padding: phone ? 14 : 20,
      title: 'Where are you going?',
      children: [
        TextFormField(
          controller: _labelCtrl,
          onChanged: _onLabelChanged,
          textInputAction: TextInputAction.search,
          style: TextStyle(fontSize: phone ? 16 : 20, fontWeight: FontWeight.w700),
          decoration: InputDecoration(
            labelText: 'Search destination',
            hintText: 'Library, station, a street or an address',
            prefixIcon: const Padding(
              padding: EdgeInsets.only(left: 14, right: 10),
              child: Icon(LucideIcons.search, size: 22, color: AppTokens.navy),
            ),
            contentPadding: EdgeInsets.symmetric(horizontal: 16, vertical: phone ? 14 : 22),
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
                _EtaChip(label: m.label, icon: m.icon, compact: phone, selected: _mode == m, onTap: () => _pickMode(m)),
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
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: _startWithoutDestination,
          icon: const Icon(LucideIcons.footprints, size: 18),
          label: const Text('Start without a destination'),
        ),
      ],
    );
  }

  String get _sharingSummary {
    if (_circles.isEmpty) return 'No circles yet';
    if (_selectedCircles.isEmpty) return 'Nobody selected';
    final names = [for (final c in _circles) if (_selectedCircles.contains(c['id'])) '${c['name']}'];
    final count = tripFollowers(_circles, _selectedCircles).length;
    return '${names.join(', ')} \u00b7 $count ${count == 1 ? 'person' : 'people'}';
  }

  Widget _detailsCard() {
    final note = _noteCtrl.text.trim();
    final arrival = _arrival;
    void toggle(_Detail d) => setState(() => _openDetail = _openDetail == d ? null : d);
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
      child: Column(
        children: [
          _DetailRow(
            icon: LucideIcons.clock,
            title: _noDestination ? 'Arrive by (optional)' : 'Arrive by',
            value: arrival == null ? 'No arrival time' : formatIst(arrival),
            open: _openDetail == _Detail.arrival,
            onTap: () => toggle(_Detail.arrival),
            children: _arrivalFields(),
          ),
          const Divider(height: 1, color: AppTokens.line),
          _DetailRow(
            icon: LucideIcons.usersRound,
            title: 'Share with',
            value: _sharingSummary,
            // With nobody to share with, say so up front rather than behind a tap.
            open: _openDetail == _Detail.sharing || _circles.isEmpty,
            onTap: () => toggle(_Detail.sharing),
            children: _sharingFields(),
          ),
          const Divider(height: 1, color: AppTokens.line),
          _DetailRow(
            icon: LucideIcons.stickyNote,
            title: 'Trip note',
            // While the field is open it shows the note itself.
            value: note.isEmpty || _openDetail == _Detail.note ? 'Optional' : note,
            open: _openDetail == _Detail.note,
            onTap: () => toggle(_Detail.note),
            children: _noteFields(),
          ),
        ],
      ),
    );
  }

  List<Widget> _arrivalFields() {
    final error = _submitted ? _etaError : null;
    final noTime = _arrival == null;
    // What the form uses when the person has not picked a time.
    final preset = _noDestination || _route != null ? null : _fallbackEta;
    return [
        if (_noDestination) ...[
          Text(
            noTime
                ? 'Optional. Without a time, we cannot check that you arrived or tell your circle if you are late.'
                : 'If you have not ended the trip by then, we ask if you are safe. If you do not answer, your circle is told.',
            style: const TextStyle(fontSize: 14, color: AppTokens.navy),
          ),
          const SizedBox(height: 10),
        ],
        if (_customTime == null && _etaMinutes == null && _route != null) ...[
          const Text('Travel time plus 10 minutes to spare', style: TextStyle(fontSize: 14, color: AppTokens.navy)),
          const SizedBox(height: 10),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            if (_noDestination)
              _EtaChip(
                label: 'No time',
                selected: noTime,
                onTap: () => setState(() {
                  _etaMinutes = null;
                  _customTime = null;
                }),
              ),
            for (final m in _etaPresets)
              _EtaChip(
                label: m == 60 ? '1 hour' : '$m min',
                selected: _customTime == null && (_etaMinutes ?? preset) == m,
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
    ];
  }

  List<Widget> _sharingFields() {
    return [
        if (_circles.isEmpty)
          const Text('You are not in any circle yet. Make one, or join one with a code, so someone can follow your trip.'),
        TripCirclePicker(
          circles: _circles,
          selected: _selectedCircles,
          buddyId: _buddyId,
          showErrors: _submitted || _circles.isEmpty,
          onSelectionChanged: (next) => setState(() {
            _selectedCircles = next;
            if (!tripFollowers(_circles, next).any((f) => f.id == _buddyId)) _buddyId = null;
          }),
          onBuddyChanged: (id) => setState(() => _buddyId = id),
          onOpenCircles: () => context.go('/circle'),
        ),
    ];
  }

  List<Widget> _noteFields() {
    return [
      Text('Anything that helps your circle, like the bus you are taking.',
          style: Theme.of(context).textTheme.bodyMedium?.copyWith(fontSize: 15)),
      const SizedBox(height: 12),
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
          onChanged: (_) => setState(() {}),
          validator: (v) =>
              (v?.trim().length ?? 0) > _noteMax ? 'Keep the note under $_noteMax characters.' : null,
        ),
    ];
  }
}

class _FormCard extends ConsumerWidget {
  final String title;
  final List<Widget> children;
  final double padding;

  const _FormCard({required this.title, required this.children, this.padding = 20});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = Theme.of(context).textTheme;
    return Container(
      padding: EdgeInsets.all(padding),
      decoration: AppTheme.cardDecoration(highContrast: ref.watch(highContrastProvider)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(title, style: t.titleLarge),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

/// One setting: its value at a glance, and its controls when opened.
class _DetailRow extends StatelessWidget {
  final IconData icon;
  final String title;
  final String value;
  final bool open;
  final VoidCallback onTap;
  final List<Widget> children;

  const _DetailRow({
    required this.icon,
    required this.title,
    required this.value,
    required this.open,
    required this.onTap,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: open,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(icon, size: 22, color: AppTokens.navy),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: AppTokens.inkMuted)),
                        Text(
                          value,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppTokens.ink),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    open ? 'Done' : 'Change',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppTokens.navy),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (open)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
      ],
    );
  }
}

class _EtaChip extends StatelessWidget {
  final String label;
  final IconData? icon;
  final bool selected;
  final VoidCallback onTap;
  final bool compact;

  const _EtaChip({required this.label, required this.selected, required this.onTap, this.icon, this.compact = false});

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
            constraints: BoxConstraints(minHeight: compact ? 44 : 52, minWidth: compact ? 64 : 88),
            child: Padding(
              padding: EdgeInsets.symmetric(horizontal: compact ? 12 : 18),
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
                      fontSize: compact ? 14 : 17,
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
