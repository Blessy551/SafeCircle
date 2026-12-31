import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import '../../features/checkin/checkin_panel.dart';
import '../../features/fakecall/fake_call_scheduler.dart';
import '../../features/trip/trip_actions.dart';
import '../../services/foreground/foreground_service.dart';
import '../../services/haptics/haptics.dart';
import '../../services/location/location_service.dart';
import '../../services/shake/shake_service.dart';
import '../../services/trip_socket/trip_socket.dart';
import '../../services/web/web_bridge.dart';
import '../providers/app_providers.dart';
import '../providers/family_providers.dart';
import '../theme/app_theme.dart';
import '../layout/breakpoints.dart';
import 'app_bottom_bar.dart';
import 'nav_pill_room.dart';
import 'sos_button.dart';

/// App-wide trip helpers: screen wake lock during a trip, web shake detection,
/// resend on page return, the trip socket, the check-in modal, the floating SOS button
/// and the "on the way" toast.
class TripRuntime extends ConsumerStatefulWidget {
  final GoRouter router;
  final Widget child;

  const TripRuntime({super.key, required this.router, required this.child});

  @override
  ConsumerState<TripRuntime> createState() => _TripRuntimeState();
}

class _TripRuntimeState extends ConsumerState<TripRuntime> {
  bool _shakeRunning = false;
  bool _restoring = false;
  StreamSubscription<void>? _delivery;
  StreamSubscription<String>? _refusedExtension;
  StreamSubscription<String>? _refusedSos;
  StreamSubscription<Map<String, dynamic>>? _tripChanged;
  String? _sosProblem;
  int _session = 0;
  bool _endingTrip = false;
  Map<String, dynamic>? _notice;
  String? _ackToast;
  Timer? _ackTimer;
  final Map<String, DateTime> _ackShownAt = {};

  static const _urgentKinds = {'sos', 'missed_checkin', 'buddy_nudge'};
  static const _openStatuses = {'active', 'checkin_due', 'alert', 'sos'};

  /// Screens where floating trip UI would get in the way: the SOS flow itself,
  /// a fake call (which must look real), and pages outside the signed-in app.
  static const _noOverlayPaths = {'/', '/login', '/sos-countdown', '/fake-call', '/checkin'};

  /// The "on the way" toast shows everywhere except where it would give the user away.
  static const _noToastPaths = {'/sos-countdown', '/fake-call'};

  /// The page on screen. A pushed page (SOS, fake call) does not change the URL, so this
  /// reads the top match rather than the URL.
  String get _path {
    final config = widget.router.routerDelegate.currentConfiguration;
    return config.lastOrNull?.matchedLocation ?? config.uri.path;
  }

  /// The router can notify in the middle of a build; rebuild after the frame.
  void _onRouteChanged() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() {});
    });
  }

  /// GPS and the Android foreground service follow the active trip: on while a trip is open
  /// (also one restored at app start), off when it ends, is cancelled, expires or the user signs out.
  void _syncTracking(Map<String, dynamic>? trip) {
    final svc = ref.read(locationBatchServiceProvider);
    final id = trip?['_id'] as String?;
    final socketState = ref.read(tripSocketProvider);
    final visibleStatus = socketState.tripId == id ? socketState.status : null;
    _syncBanner(id == null ? null : visibleStatus ?? trip?['status'] as String? ?? 'active');
    if (id == null) {
      if (svc.activeTripId != null) svc.stopTracking();
      unawaited(ForegroundTripService.stop());
    } else if (svc.activeTripId != id) {
      unawaited(() async {
        final status = await svc.startTracking(id);
        // Android 14+ refuses a location foreground service without location access.
        if (mounted && status == GpsStatus.on && ref.read(activeTripProvider)?['_id'] == id) {
          await _startForeground(trip!);
        }
      }());
    }
  }

  Future<void> _startForeground(Map<String, dynamic> trip) async {
    final destination = (trip['destination'] as Map?)?['label'] as String? ?? '';
    final socket = ref.read(tripSocketProvider);
    final current = socket.tripId == trip['_id'] ? socket.status : null;
    await ForegroundTripService.start(destination, status: current ?? trip['status'] as String?);
  }

  void _syncBanner(String? status) {
    if (!kIsWeb) return;
    WebBridge.setTripStatus(status == null ? '' : status == 'active'
        ? 'Trip in progress. Open Cove for details.'
        : ForegroundTripService.statusText('', status));
  }

  /// The server ended the trip (expired, stale, or ended on another device). Under duress the
  /// traveller only ever gets the status they are meant to see, so this matches their screen.
  void _onServerStatus(String? status) {
    final trip = ref.read(activeTripProvider);
    if (status == null || trip == null) return;
    if (ref.read(tripSocketProvider).tripId != trip['_id']) return;
    if (_openStatuses.contains(status)) {
      _syncBanner(status);
      final destination = (trip['destination'] as Map?)?['label'] as String? ?? '';
      unawaited(ForegroundTripService.update(destination, status));
      return;
    }
    ref.read(activeTripProvider.notifier).state = null;
    // There may be a newer open trip, such as the one an SOS opened after this one ended.
    unawaited(_catchUp());
  }

  /// One trip socket while a trip is open and the user is signed in, on every screen.
  void _syncSocket() {
    final socket = ref.read(tripSocketProvider.notifier);
    final id = ref.read(activeTripProvider)?['_id'] as String?;
    if (id != null && ref.read(authProvider).authenticated) {
      socket.connect(id);
    } else {
      socket.disconnect();
    }
  }

  /// Shows how someone answered, such as "NAME is on the way", for a few seconds. The socket and the notifications
  /// poll can both report the same ack; the second report within two minutes is skipped.
  void _showAckToast(String text) {
    final shown = _ackShownAt[text];
    if (shown != null && DateTime.now().difference(shown) < const Duration(minutes: 2)) return;
    _ackShownAt[text] = DateTime.now();
    _ackTimer?.cancel();
    _ackTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) setState(() => _ackToast = null);
    });
    setState(() => _ackToast = text);
  }

  /// After a reload or a new sign-in the app forgets the trip; ask the server for an open one.
  /// False when the server could not be asked.
  Future<bool> _restoreActiveTrip() async {
    if (_restoring || ref.read(activeTripProvider) != null) return true;
    if (!ref.read(authProvider).authenticated) return true;
    _restoring = true;
    final session = _session;
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/trips');
      final trips = List<Map<String, dynamic>>.from((res['trips'] as List?) ?? []);
      final open = trips.where((t) => _openStatuses.contains(t['status'])).toList();
      if (open.isEmpty || !mounted || session != _session) return true;
      final links = await _shareLinksFor(open.first['_id'] as String);
      if (mounted && session == _session && ref.read(activeTripProvider) == null) {
        ref.read(activeTripProvider.notifier).state = {
          ...open.first,
          'shareLinks': links,
          'contacts': <Map<String, dynamic>>[],
        };
      }
      return true;
    } catch (error) {
      debugPrint('Could not restore trip: ${error.runtimeType}');
      return false;
    } finally {
      if (session == _session) _restoring = false;
    }
  }

  Timer? _catchUpTimer;

  /// Restores the open trip and the profile, and keeps asking until the server has answered: the
  /// app may have been opened without a signal.
  Future<void> _catchUp() async {
    _catchUpTimer?.cancel();
    _catchUpTimer = null;
    if (!mounted || !ref.read(authProvider).authenticated) return;
    final trip = _restoreActiveTrip();
    final profile = ref.read(authProvider.notifier).refreshIfStale();
    final done = await trip & await profile;
    if (!mounted || done) return;
    _catchUpTimer?.cancel();
    _catchUpTimer = Timer(const Duration(seconds: 15), _catchUp);
  }

  /// The trip's live share links; an empty list if they cannot be fetched, so restore still works.
  Future<List<Map<String, dynamic>>> _shareLinksFor(String tripId) async {
    try {
      final res = await ref.read(apiClientProvider).request('GET', '/trips/$tripId/share-links');
      return List<Map<String, dynamic>>.from((res['shareLinks'] as List?) ?? []);
    } catch (_) {
      return <Map<String, dynamic>>[];
    }
  }

  /// Kept so dispose can stop shake detection without touching ref.
  late final ShakeService _shake;

  /// Checks once a day, when the app comes back to the front, that the SOS phones are current.
  AppLifecycleListener? _lifecycle;

  void _onResume() {
    _syncSosRecipients();
    // Timers do not run while the phone sleeps.
    if (_catchUpTimer != null) unawaited(_catchUp());
  }

  void _syncSosRecipients() {
    if (!ref.read(authProvider).authenticated) return;
    unawaited(ref.read(sosRecipientsCacheProvider).refreshIfStale());
  }

  @override
  void initState() {
    super.initState();
    _delivery = ref.read(outboxServiceProvider).emergencyDelivered.listen((_) {
      if (!mounted) return;
      if (_sosProblem != null) setState(() => _sosProblem = null);
      unawaited(_catchUp());
    });
    // The check-in is still waiting for an answer, so ask again, without "Not yet".
    _refusedExtension = ref.read(outboxServiceProvider).extensionRefused.listen((tripId) {
      if (!mounted || ref.read(activeTripProvider)?['_id'] != tripId) return;
      ref.read(extensionsUsedUpProvider.notifier).state = true;
      ref.read(checkinDueProvider.notifier).state = true;
    });
    _tripChanged = ref.read(outboxServiceProvider).tripChanged.listen((next) {
      final trip = mounted ? ref.read(activeTripProvider) : null;
      if (trip == null || trip['_id'] != next['_id']) return;
      ref.read(activeTripProvider.notifier).state = {...trip, 'expectedArrival': next['expectedArrival']};
    });
    _refusedSos = ref.read(outboxServiceProvider).sosRefused.listen((text) {
      if (!mounted) return;
      Haptics.vibrate(800);
      setState(() => _sosProblem = text);
    });
    _shake = ref.read(shakeServiceProvider);
    widget.router.routerDelegate.addListener(_onRouteChanged);
    if (kIsWeb) {
      WebBridge.onPageVisible(_onPageVisible);
    }
    _lifecycle = AppLifecycleListener(onResume: _onResume);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _syncSosRecipients();
      _syncTracking(ref.read(activeTripProvider));
      _syncSocket();
      unawaited(_catchUp());
    });
  }

  void _onPageVisible() {
    // Browsers drop the wake lock when the tab is hidden; take it again.
    if (ref.read(activeTripProvider) != null) {
      unawaited(WakelockPlus.enable().catchError((_) {}));
    }
    unawaited(() async {
      await ref.read(locationBatchServiceProvider).sendNow();
      await ref.read(outboxServiceProvider).flush();
    }());
  }

  void _syncWakelock(bool tripActive) {
    final f = tripActive ? WakelockPlus.enable() : WakelockPlus.disable();
    unawaited(f.catchError((_) {}));
  }

  /// Web: shake works whenever the page is open. Android: only while a trip runs, when the
  /// foreground service and its wake lock keep the sensor events coming with the screen off.
  void _syncShake() {
    final user = ref.read(authProvider).user;
    final tripOpen = kIsWeb || ref.read(activeTripProvider) != null;
    final enabled = ((user?['shakeEnabled'] as bool?) ?? true) && tripOpen;
    final allowed = ref.read(motionPermissionProvider);
    final threshold = ref.read(shakeSensitivityProvider);
    final shake = _shake;

    if (enabled && allowed) {
      shake.start(
        thresholdG: threshold,
        onShakeDetected: () {
          // Someone in trouble keeps shaking; one countdown is enough.
          if (!ref.read(sosInProgressProvider).value) widget.router.push('/sos-countdown?by=shake');
        },
      );
      _shakeRunning = true;
    } else if (_shakeRunning) {
      shake.stop();
      _shakeRunning = false;
    }
  }

  @override
  void didUpdateWidget(TripRuntime oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router != widget.router) {
      oldWidget.router.routerDelegate.removeListener(_onRouteChanged);
      widget.router.routerDelegate.addListener(_onRouteChanged);
    }
  }

  /// "I'm safe" in the check-in modal. The PIN dialog opens in the app's navigator, which is
  /// under the modal, so the modal steps aside until the dialog is done.
  Future<bool> _endTripFromCheckin() async {
    final navigator = widget.router.routerDelegate.navigatorKey.currentContext;
    if (navigator == null) return false;
    setState(() => _endingTrip = true);
    try {
      return await markTripArrived(navigator, ref);
    } finally {
      if (mounted) setState(() => _endingTrip = false);
    }
  }

  void _onCheckinAnswered(String answer) {
    if (answer == 'safe') widget.router.go('/home');
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_onRouteChanged);
    _delivery?.cancel();
    _refusedExtension?.cancel();
    _refusedSos?.cancel();
    _tripChanged?.cancel();
    _lifecycle?.dispose();
    _shake.stop();
    _ackTimer?.cancel();
    _catchUpTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<Map<String, dynamic>?>(activeTripProvider, (prev, next) {
      if ((prev != null) != (next != null)) _syncWakelock(next != null);
      if (prev?['_id'] != next?['_id']) {
        ref.read(extensionsUsedUpProvider.notifier).state = false;
        ref.read(checkinDueProvider.notifier).state = next?['status'] == 'checkin_due';
      }
      _syncTracking(next);
      _syncSocket();
      if ((prev != null) != (next != null)) _syncShake();
      if (next == null) ref.read(checkinDueProvider.notifier).state = false;
    });
    ref.listen<AsyncValue<GpsState>>(gpsStateProvider, (prev, next) {
      final before = prev?.valueOrNull?.status;
      final now = next.valueOrNull?.status;
      const off = {GpsStatus.denied, GpsStatus.serviceDisabled};
      if (before == now || (!off.contains(before) && !off.contains(now))) return;
      ref.read(tripSocketProvider.notifier).beatNow();
      // Without location the service could not start with the trip.
      final trip = ref.read(activeTripProvider);
      if (now == GpsStatus.on && trip != null) unawaited(_startForeground(trip));
    });
    ref.listen<TripSocketState>(tripSocketProvider, (prev, next) {
      if (next.status != prev?.status) _onServerStatus(next.status);
      if (prev?.status == 'sos' && next.status != 'sos') _ackShownAt.clear();
      final ack = next.latestAck;
      if (ack != null && !identical(ack, prev?.latestAck)) _showAckToast(ack.text);
    });
    ref.listen<bool>(checkinDueProvider, (prev, next) {
      if (next && prev != true) {
        if (kIsWeb) WebBridge.playAlertTone();
        Haptics.vibrate(600);
      }
    });
    ref.listen<AuthState>(authProvider, (prev, next) {
      _syncShake();
      _syncSocket();
      if (next.authenticated && prev?.authenticated != true) {
        unawaited(ref.read(outboxServiceProvider).flush());
        unawaited(_catchUp());
        unawaited(ref.read(sosRecipientsCacheProvider).refresh());
      }
      if (!next.authenticated) {
        _session++;
        _sosProblem = null;
        _restoring = false;
        ref.read(activeTripProvider.notifier).state = null;
        if (prev?.authenticated == true) unawaited(ref.read(sosRecipientsCacheProvider).clear());
      }
    });
    ref.listen<NotificationsState>(notificationsProvider, (_, next) {
      final current = _notice;
      if (current != null && !next.items.any((n) => n['id'] == current['id'] && n['read'] != true)) {
        setState(() => _notice = null);
      }
      // Answers to the user's own trip: show the toast, not the circle banner.
      final myId = ref.read(authProvider).user?['id'];
      bool answersMe(Map<String, dynamic> n) =>
          const {'on_the_way', 'contact_checking', 'contact_reached'}.contains(n['kind']) &&
          (n['kind'] == 'on_the_way' || n['fromUserId'] == myId);
      for (final n in next.fresh.where(answersMe)) {
        _showAckToast(n['text'] as String? ?? '');
      }
      // The check-in panel asks this one. The notice can get here before the socket or heartbeat.
      final tripId = ref.read(activeTripProvider)?['_id'];
      if (tripId != null && next.fresh.any((n) => n['kind'] == 'checkin_due' && n['tripId'] == tripId)) {
        ref.read(checkinDueProvider.notifier).state = true;
        // Without the socket, the question and its deadline would wait for the next heartbeat.
        ref.read(tripSocketProvider.notifier).beatNow();
      }
      final fresh = next.fresh.where((n) => n['kind'] != 'checkin_due' && !answersMe(n)).toList();
      if (fresh.isEmpty) return;
      final urgent = fresh.firstWhere(
        (n) => _urgentKinds.contains(n['kind']),
        orElse: () => fresh.first,
      );
      if (urgent['kind'] == 'connection_lost' &&
          _urgentKinds.contains(current?['kind']) &&
          next.items.any((n) => n['id'] == current?['id'] && n['read'] != true)) {
        return;
      }
      if (_urgentKinds.contains(urgent['kind'])) {
        if (kIsWeb) WebBridge.playAlertTone();
        Haptics.vibrate(800);
      }
      setState(() => _notice = urgent);
    });
    ref.listen<FakeCallState>(fakeCallProvider, (prev, next) {
      // A scheduled fake call came due somewhere else in the app: open the ringing screen.
      // On /fake-call the screen picks the ring up itself. It never interrupts an SOS
      // countdown or a check-in; there the call is dropped.
      if (!next.ringPending || next.ringCount == prev?.ringCount || _path == '/fake-call') return;
      if (_path == '/sos-countdown' || _path == '/checkin' || ref.read(checkinDueProvider)) {
        ref.read(fakeCallProvider.notifier)
          ..takeRing()
          ..clearNotification();
        return;
      }
      widget.router.go('/fake-call');
    });
    ref.listen(motionPermissionProvider, (_, __) => _syncShake());
    ref.listen(shakeSensitivityProvider, (_, __) => _syncShake());
    if (!_shakeRunning) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_shakeRunning) _syncShake();
      });
    }

    final checkinDue = ref.watch(checkinDueProvider);
    final tripActive = ref.watch(activeTripProvider) != null;
    final path = _path;
    final overlayAllowed = !_noOverlayPaths.contains(path);
    // On phones every screen has the bottom bar, with SOS or Call 112 in it, so the
    // floating SOS button is only for tablets and desktops during a trip.
    final phone = context.isMobile;
    final signedIn = ref.watch(authProvider).authenticated;
    final showSos = tripActive && overlayAllowed && !phone;
    final showCheckin = tripActive && checkinDue && overlayAllowed;
    // Banners and toasts wait while they would give the user away; they show once that screen closes.
    final disguised = _noToastPaths.contains(path);
    final notice = disguised ? null : _notice;
    final ackToast = disguised ? null : _ackToast;

    // The SOS screen still says the SOS will send, so this shows there too. A fake call must look real.
    final sosProblem = path == '/fake-call' ? null : _sosProblem;
    final page = _withNotice(widget.child, notice, sosProblem);

    final bottomInset = phone ? 0.0 : MediaQuery.paddingOf(context).bottom;
    final stack = Stack(
      children: [
        Positioned.fill(child: page),
        if (showSos)
          Positioned(
            right: 20,
            bottom: bottomInset + 24,
            child: SosButton(pulse: true, onPressed: () => widget.router.push('/sos-countdown')),
          ),
        if (showCheckin)
          Positioned.fill(
            child: Offstage(
              offstage: _endingTrip,
              child: _CheckinModal(
                onAnswered: _onCheckinAnswered,
                onHelp: (id) => widget.router.push('/sos-countdown', extra: id),
                onSafe: _endTripFromCheckin,
              ),
            ),
          ),
        if (ackToast != null)
          Positioned(
            left: 16,
            right: 16,
            bottom: bottomInset + 104,
            child: _AckToast(
              text: ackToast,
              onClose: () => setState(() => _ackToast = null),
            ),
          ),
      ],
    );
    if (!phone) return stack;
    // The floating pill sits beside the page and any check-in, so SOS stays one tap away. Across
    // the bottom the page ends above it; upright, the page keeps its layout and only the list
    // items level with the pill step aside.
    final side = ref.watch(navSideProvider);
    final safeBottom = MediaQuery.paddingOf(context).bottom;
    final insets = NavPill.pageInsets(side, safeBottom);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ColoredBox(
      color: AppTokens.background,
      child: Stack(
        children: [
          // The page keeps its place in the tree when the side changes, so nothing open is lost.
          AnimatedPositioned(
            duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 320),
            curve: Curves.easeOutCubic,
            left: insets.left,
            right: insets.right,
            top: 0,
            bottom: insets.bottom,
            child: _withPillZone(
              side,
              _dockFor(path),
              MediaQuery.removePadding(context: context, removeBottom: side == NavSide.bottom, child: stack),
            ),
          ),
          Positioned.fill(
            child: AppBottomBar(
              path: path,
              signedIn: signedIn,
              tripActive: tripActive,
              router: widget.router,
              side: side,
              dock: _dockFor(path),
            ),
          ),
        ],
      ),
    );
  }

  /// Tells the page's list items where the upright pill is, so they can step aside for it.
  /// The zone widget is always there, so changing sides never rebuilds the page from scratch.
  Widget _withPillZone(NavSide side, ValueListenable<double?> dock, Widget page) {
    final screen = MediaQuery.sizeOf(context);
    final padding = MediaQuery.paddingOf(context);
    return NavPillZone(
      zoneAt: (dockTop) => NavPill.sideZone(side, screen, padding, dockTop: dockTop),
      dock: dock,
      onLeft: side == NavSide.left,
      child: page,
    );
  }

  /// Used off Home, where the upright pill always rests in its usual place.
  static final _undocked = ValueNotifier<double?>(null);

  /// The live map on Home docks the upright pill beside it; nowhere else does.
  ValueListenable<double?> _dockFor(String path) => path == '/home' ? ref.read(navPillDockProvider) : _undocked;

  /// The page always sits at the same place in the tree, banner or not. Wrapping it only
  /// when a banner arrives would rebuild every open screen from scratch, an SOS countdown included.
  Widget _withNotice(Widget page, Map<String, dynamic>? notice, String? sosProblem) {
    return Column(
      children: [
        if (sosProblem != null)
          _SosProblemBanner(text: sosProblem, onClose: () => setState(() => _sosProblem = null))
        else if (notice != null)
          _FamilyNoticeBanner(
            notice: notice,
            onView: () {
              setState(() => _notice = null);
              openNotice(widget.router, notice, ref.read(authProvider).user?['id'] as String?);
            },
            onClose: () => setState(() => _notice = null),
          ),
        Expanded(
          child: MediaQuery.removePadding(
            context: context,
            removeTop: notice != null || sosProblem != null,
            child: page,
          ),
        ),
      ],
    );
  }
}

/// Check-in as a modal over whatever screen is open. It cannot be dismissed
/// by tapping outside: one of the answers has to be chosen.
class _CheckinModal extends StatelessWidget {
  final void Function(String answer) onAnswered;
  final void Function(String id) onHelp;

  final Future<bool> Function() onSafe;

  const _CheckinModal({required this.onAnswered, required this.onHelp, required this.onSafe});

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: Stack(
        children: [
          ModalBarrier(dismissible: false, color: AppTokens.ink.withValues(alpha: 0.55)),
          SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 480),
                  child: Semantics(
                    scopesRoute: true,
                    namesRoute: true,
                    explicitChildNodes: true,
                    label: 'Safety check-in',
                    child: FocusScope(
                      autofocus: true,
                      child: Container(
                        padding: const EdgeInsets.all(24),
                        decoration: AppTheme.cardDecoration(),
                        child: CheckinPanel(onAnswered: onAnswered, onHelp: onHelp, onSafe: onSafe),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Someone in the circle tapped "I am on my way". Sits above the floating SOS button.
class _AckToast extends StatelessWidget {
  final String text;
  final VoidCallback onClose;

  const _AckToast({required this.text, required this.onClose});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 480),
        child: Material(
          color: AppTokens.navy,
          elevation: 6,
          borderRadius: BorderRadius.circular(16),
          child: Semantics(
            liveRegion: true,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 4, 8),
              child: Row(
                children: [
                  const Icon(LucideIcons.footprints, color: AppTokens.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      text,
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                    ),
                  ),
                  TextButton(
                    onPressed: onClose,
                    child: const Text(
                      'Close',
                      style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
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

/// The traveller's own SOS reached the server but went to nobody.
class _SosProblemBanner extends StatelessWidget {
  final String text;
  final VoidCallback onClose;

  const _SosProblemBanner({required this.text, required this.onClose});

  @override
  Widget build(BuildContext context) {
    const action = TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 16);
    return Material(
      color: AppTokens.sosRed,
      child: SafeArea(
        bottom: false,
        child: Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 4, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(text, style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800)),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TextButton(
                      onPressed: () => launchUrl(Uri.parse('tel:112')),
                      child: const Text('Call 112', style: action),
                    ),
                    TextButton(onPressed: onClose, child: const Text('Close', style: action)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Someone in your circles started a trip, pressed SOS, missed a check-in or arrived.
class _FamilyNoticeBanner extends StatelessWidget {
  final Map<String, dynamic> notice;
  final VoidCallback onView;
  final VoidCallback onClose;

  const _FamilyNoticeBanner({
    required this.notice,
    required this.onView,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    final sos = notice['kind'] == 'sos';
    final icon = switch (notice['kind']) {
      'connection_lost' => LucideIcons.wifiOff,
      'sos' => LucideIcons.siren,
      'missed_checkin' || 'buddy_nudge' => LucideIcons.bellRing,
      'arrived' => LucideIcons.badgeCheck,
      _ => LucideIcons.navigation,
    };
    return Material(
      color: sos ? AppTokens.sosRed : AppTokens.navy,
      child: SafeArea(
        bottom: false,
        child: Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 4, 10),
            child: Row(
              children: [
                Icon(icon, color: sos ? Colors.white : AppTokens.accent),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    notice['text'] as String? ?? '',
                    style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w800),
                  ),
                ),
                TextButton(
                  onPressed: onView,
                  child: Text(
                    'View',
                    style: TextStyle(
                      color: sos ? Colors.white : AppTokens.accent,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: onClose,
                  child: const Text(
                    'Close',
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: 16),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
