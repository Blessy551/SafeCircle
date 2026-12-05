import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'core/providers/app_providers.dart';
import 'core/theme/app_theme.dart';
import 'core/widgets/app_shell.dart';
import 'core/widgets/trip_runtime.dart';
import 'features/auth/login_screen.dart';
import 'features/checkin/checkin_screen.dart';
import 'features/circle/circle_screen.dart';
import 'features/demo/demo_screen.dart';
import 'features/family/family_groups_screen.dart';
import 'features/family/family_person_screen.dart';
import 'features/family/notifications_screen.dart';
import 'features/fakecall/fake_call_screen.dart';
import 'features/home/home_screen.dart';
import 'features/places/places_screen.dart';
import 'features/settings/settings_screen.dart';
import 'features/sos/sos_countdown_screen.dart';
import 'features/trip/live_trip_screen.dart';
import 'features/trip/start_trip_screen.dart';
import 'services/foreground/foreground_service.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  ForegroundTripService.init();

  final container = ProviderContainer();
  await container.read(outboxServiceProvider).init();
  await container.read(authProvider.notifier).init();

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SafeCircleApp(),
    ),
  );
}

class SafeCircleApp extends ConsumerWidget {
  const SafeCircleApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final auth = ref.watch(authProvider);
    final highContrast = ref.watch(highContrastProvider);

    final router = GoRouter(
      initialLocation: '/home',
      redirect: (context, state) {
        if (auth.loading) return null;
        final loggingIn = state.matchedLocation == '/login';
        if (!auth.authenticated && !loggingIn) return '/login';
        if (auth.authenticated && loggingIn) return '/home';
        return null;
      },
      routes: [
        GoRoute(
          path: '/login',
          builder: (context, state) => const LoginScreen(),
        ),
        ShellRoute(
          builder: (context, state, child) {
            final loc = state.matchedLocation;
            int idx = 0;
            if (loc.startsWith('/circle')) {
              idx = 1;
            } else if (loc.startsWith('/places')) {
              idx = 2;
            } else if (loc.startsWith('/settings')) {
              idx = 3;
            }

            return AppShell(
              currentIndex: idx,
              showSosFab: idx == 0,
              child: child,
            );
          },
          routes: [
            GoRoute(path: '/home', builder: (_, __) => const HomeScreen()),
            GoRoute(path: '/circle', builder: (_, __) => const CircleScreen()),
            GoRoute(path: '/places', builder: (_, __) => const PlacesScreen()),
            GoRoute(path: '/settings', builder: (_, __) => const SettingsScreen()),
          ],
        ),
        GoRoute(path: '/start-trip', builder: (_, __) => const StartTripScreen()),
        GoRoute(path: '/live-trip', builder: (_, __) => const LiveTripScreen()),
        GoRoute(path: '/sos-countdown', builder: (_, __) => const SosCountdownScreen()),
        GoRoute(path: '/checkin', builder: (_, __) => const CheckinScreen()),
        GoRoute(path: '/fake-call', builder: (_, __) => const FakeCallScreen()),
        GoRoute(path: '/demo', builder: (_, __) => const DemoScreen()),
        GoRoute(path: '/family', builder: (_, __) => const FamilyGroupsScreen()),
        GoRoute(
          path: '/family/person/:userId',
          builder: (_, state) => FamilyPersonScreen(userId: state.pathParameters['userId']!),
        ),
        GoRoute(path: '/notifications', builder: (_, __) => const NotificationsScreen()),
      ],
    );

    return MaterialApp.router(
      title: 'SafeCircle',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light(highContrast: highContrast),
      routerConfig: router,
      builder: (context, child) => TripRuntime(
        router: router,
        child: child ?? const SizedBox.shrink(),
      ),
    );
  }
}
