import 'dart:async';
import 'package:flutter/foundation.dart' show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/providers/app_providers.dart';
import 'core/providers/family_providers.dart';
import 'core/layout/breakpoints.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/app_shell.dart';
import 'core/widgets/trip_runtime.dart';
import 'features/account/delete_account_screen.dart';
import 'features/auth/login_screen.dart';
import 'features/checkin/checkin_screen.dart';
import 'features/circle/circle_screen.dart';
import 'features/circle/circle_detail_screen.dart';
import 'features/family/trip_activity_screen.dart';
import 'features/family/family_person_screen.dart';
import 'features/family/notifications_screen.dart';
import 'features/fakecall/fake_call_screen.dart';
import 'features/home/home_screen.dart';
import 'features/landing/landing_screen.dart';
import 'features/legal/privacy_screen.dart';
import 'features/onboarding/onboarding_state.dart';
import 'features/onboarding/tour_host.dart';
import 'features/onboarding/welcome_screen.dart';
import 'features/places/places_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/sos/sos_countdown_screen.dart';
import 'features/trip/live_trip_screen.dart';
import 'features/trip/start_trip_screen.dart';
import 'features/update/app_update.dart';
import 'features/fakecall/fake_call_scheduler.dart';
import 'features/fakecall/fake_call_voice_license.dart';
import 'services/foreground/foreground_service.dart';
import 'services/notifications/fake_call_notification.dart';
import 'services/push/firebase_push_messaging.dart';
import 'services/push/push_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ForegroundTripService.init();
  registerFakeCallVoiceLicense();

  final notifications = FlutterLocalNotificationsPlugin();
  final fakeCallNotifier = LocalFakeCallNotifier(notifications);
  await fakeCallNotifier.init();
  final container = ProviderContainer(
    overrides: [
      fakeCallNotifierProvider.overrideWithValue(fakeCallNotifier),
      // Android only: the website never starts Firebase.
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
        pushServiceProvider.overrideWith((ref) {
          final push = PushService(ref.watch(apiClientProvider), FirebasePushMessaging(notifications));
          ref.onDispose(push.dispose);
          return push;
        }),
    ],
  );
  await container.read(apiClientProvider).loadTokens();
  await container.read(outboxServiceProvider).init();
  await container.read(outboxServiceProvider).bindLegacyEntries();
  try {
    await container.read(sosRecipientsCacheProvider).init();
  } catch (e) {
    debugPrint('Could not open the SOS phone cache: $e');
  }
  await _restoreDisplaySettings(container);
  container.read(welcomeSeenProvider.notifier).state = await readWelcomeSeen();
  await container.read(authProvider.notifier).init();
  // Someone already signed in (an update from an older version) has no need for the welcome.
  if (container.read(authProvider).authenticated && !container.read(welcomeSeenProvider)) {
    await markWelcomeSeen(container.read(welcomeSeenProvider.notifier));
  }
  unawaited(container.read(outboxServiceProvider).flush());
  await checkForcedUpdate(container);
  // Only the web landing page uses Inter. The app never waits on a font download, which on a
  // weak signal would hold back the first screen, and the SOS button, by up to 3 seconds.
  if (kIsWeb) await _prewarmFonts();

  // Not awaited: Firebase must never hold back the first screen or the SOS button.
  unawaited(container.read(pushServiceProvider)?.start());

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SafeCircleApp(),
    ),
  );
}

/// High contrast, shake sensitivity and the navigation side are device settings: kept across launches, so someone
/// who needs high contrast does not have to turn it on again every time.
Future<void> _restoreDisplaySettings(ProviderContainer container) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final contrast = prefs.getBool(_highContrastKey);
    if (contrast != null) container.read(highContrastProvider.notifier).state = contrast;
    final sensitivity = prefs.getDouble(_shakeSensitivityKey);
    if (sensitivity != null) container.read(shakeSensitivityProvider.notifier).state = sensitivity;
    final side = NavSide.values.asNameMap()[prefs.getString(_navSideKey)];
    if (side != null) container.read(navSideProvider.notifier).state = side;
    container.listen<NavSide>(navSideProvider, (_, v) => unawaited(prefs.setString(_navSideKey, v.name)));
    container.listen<bool>(highContrastProvider, (_, v) => unawaited(prefs.setBool(_highContrastKey, v)));
    container.listen<double>(shakeSensitivityProvider, (_, v) => unawaited(prefs.setDouble(_shakeSensitivityKey, v)));
  } catch (e) {
    debugPrint('Could not restore display settings: $e');
  }
}

const _highContrastKey = 'settings.highContrast';
const _shakeSensitivityKey = 'settings.shakeSensitivity';
const _navSideKey = 'settings.navSide';

/// Loads every Inter weight the landing page uses before the first frame, so
/// text paints once in the right font instead of reflowing when it arrives.
Future<void> _prewarmFonts() async {
  for (final weight in const [FontWeight.w400, FontWeight.w500, FontWeight.w600, FontWeight.w700, FontWeight.w800]) {
    GoogleFonts.inter(fontWeight: weight);
  }
  try {
    await GoogleFonts.pendingFonts().timeout(const Duration(seconds: 3));
  } catch (e) {
    debugPrint('Inter prewarm did not finish, continuing with fallback: $e');
  }
}

class SafeCircleApp extends ConsumerStatefulWidget {
  const SafeCircleApp({super.key});

  @override
  ConsumerState<SafeCircleApp> createState() => _SafeCircleAppState();
}

class _SafeCircleAppState extends ConsumerState<SafeCircleApp> {
  /// Tells the router to re-run its redirect when auth changes, so the router
  /// itself is created once instead of on every rebuild.
  final _authChanges = ValueNotifier<int>(0);
  late final GoRouter _router = _buildRouter();
  final _messengerKey = GlobalKey<ScaffoldMessengerState>();
  StreamSubscription<void>? _expiredSub;
  final _pushSubs = <StreamSubscription<void>>[];

  @override
  void initState() {
    super.initState();
    // The router sends the user to /login on its own; this says why.
    _expiredSub = ref.read(apiClientProvider).sessionExpired.listen((_) {
      _messengerKey.currentState?.showSnackBar(
        const SnackBar(content: Text('Your session expired. Sign in again.')),
      );
    });
    final push = ref.read(pushServiceProvider);
    if (push == null) return;
    // After the first frame the router is ready, and main() has already restored the session.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _pushSubs
        ..add(push.received.listen((_) => unawaited(ref.read(notificationsProvider.notifier).refresh())))
        ..add(push.taps.listen(_onPushTap));
    });
  }

  Future<void> _onPushTap(Map<String, dynamic> data) async {
    unawaited(ref.read(notificationsProvider.notifier).refresh());
    var auth = ref.read(authProvider);
    if (auth.loading) auth = await ref.read(authProvider.notifier).stream.firstWhere((a) => !a.loading);
    if (mounted) openPush(_router, data, auth);
  }

  GoRouter _buildRouter() {
    return GoRouter(
      initialLocation: kIsWeb ? '/' : '/home',
      refreshListenable: _authChanges,
      redirect: (context, state) {
        final path = state.matchedLocation;
        // An Android build that is too old shows only the update screen, and SOS.
        if (ref.read(updateRequiredProvider)) return updateAllowedPaths.contains(path) ? null : '/update';
        if (path == '/update') return '/home';
        final auth = ref.read(authProvider);
        if (auth.loading) return null;
        // Readable without an account: the landing page, the privacy policy and account deletion.
        // The welcome pages too: shown before the first sign-in, and again from Settings.
        if (path == '/' || path == '/privacy' || path == '/delete-account' || path == '/welcome') return null;
        final loggingIn = state.matchedLocation == '/login';
        final welcome = shouldShowWelcome(
          isWeb: kIsWeb,
          authenticated: auth.authenticated,
          welcomeSeen: ref.read(welcomeSeenProvider),
        );
        if (welcome) return '/welcome';
        if (!auth.authenticated && !loggingIn) return '/login';
        if (auth.authenticated && loggingIn) return '/home';
        return null;
      },
      routes: [
        GoRoute(path: '/', builder: (_, __) => const LandingScreen()),
        GoRoute(path: '/welcome', builder: (_, __) => const WelcomeScreen()),
        GoRoute(
          path: '/login',
          builder: (context, state) => const LoginScreen(),
        ),
        ShellRoute(
          builder: (context, state, child) => AppShell(location: state.matchedLocation, child: child),
          routes: [
            GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
            GoRoute(
              path: '/start-trip',
              builder: (_, state) => StartTripScreen(
                destination: state.extra is Map<String, dynamic> ? state.extra as Map<String, dynamic> : null,
                noDestination: state.extra == StartTripScreen.withoutDestination,
              ),
            ),
            GoRoute(path: '/live-trip', builder: (_, __) => const LiveTripScreen()),
            GoRoute(path: '/following', builder: (_, __) => const TripActivityScreen()),
            GoRoute(path: '/circle', builder: (_, __) => const CircleScreen()),
            GoRoute(path: '/places', builder: (_, __) => const PlacesScreen()),
            GoRoute(path: '/settings', builder: (_, __) => const SettingsScreen()),
          ],
        ),
        GoRoute(path: '/sos-countdown', builder: (_, state) => SosCountdownScreen(
          helpId: state.extra is String ? state.extra as String : null,
          triggeredBy: state.uri.queryParameters['by'] == 'shake' ? 'shake' : 'button',
        )),
        GoRoute(path: '/update', builder: (_, __) => const UpdateRequiredScreen()),
        GoRoute(path: '/privacy', builder: (_, __) => const PrivacyScreen()),
        GoRoute(path: '/delete-account', builder: (_, __) => const DeleteAccountScreen()),
        GoRoute(path: '/checkin', builder: (_, __) => const CheckinScreen()),
        GoRoute(path: '/fake-call', builder: (_, __) => const FakeCallScreen()),
        // Family groups became circles.
        GoRoute(path: '/family', redirect: (_, __) => '/circle'),
        GoRoute(
          path: '/circle/:id',
          builder: (_, state) => CircleDetailScreen(circleId: state.pathParameters['id']!),
        ),
        GoRoute(path: '/activity', redirect: (_, __) => '/following'),
        GoRoute(
          path: '/family/person/:userId',
          builder: (_, state) => FamilyPersonScreen(userId: state.pathParameters['userId']!),
        ),
        GoRoute(path: '/notifications', builder: (_, __) => const NotificationsScreen()),
      ],
    );
  }

  @override
  void dispose() {
    _expiredSub?.cancel();
    for (final sub in _pushSubs) {
      sub.cancel();
    }
    _router.dispose();
    _authChanges.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(authProvider, (_, next) {
      _authChanges.value++;
      ref.read(pushServiceProvider)?.onAuth(signedIn: next.authenticated);
    });
    ref.listen(updateRequiredProvider, (_, __) => _authChanges.value++);
    ref.listen(welcomeSeenProvider, (_, __) => _authChanges.value++);
    final highContrast = ref.watch(highContrastProvider);

    return MaterialApp.router(
      title: 'Cove',
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: _messengerKey,
      theme: AppTheme.light(highContrast: highContrast),
      routerConfig: _router,
      builder: (context, child) => Theme(
        data: AppTheme.light(highContrast: highContrast, compact: context.isMobile),
        child: TourHost(
          router: _router,
          child: TripRuntime(
            router: _router,
            child: child ?? const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}
