import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/features/onboarding/onboarding_state.dart';
import 'package:safecircle/features/onboarding/tour_anchor.dart';
import 'package:safecircle/features/onboarding/tour_host.dart';
import 'package:safecircle/features/onboarding/welcome_screen.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _SignedOut extends AuthNotifier {
  _SignedOut(super.api) {
    state = const AuthState(loading: false, authenticated: false);
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api) {
    state = const AuthState(loading: false, authenticated: true, user: {'name': 'Ananya'});
  }
}

/// Home with three tour stops: a Home tab, an SOS button and the Settings gear.
class _FakeHome extends StatelessWidget {
  final VoidCallback onSos;

  const _FakeHome({required this.onSos});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Column(
        children: [
          const TourAnchor(stop: TourStop.settings, child: SizedBox(width: 48, height: 48, child: Text('Gear'))),
          const Spacer(),
          Row(
            children: [
              const TourAnchor(stop: TourStop.home, child: SizedBox(width: 80, height: 50, child: Text('Home tab'))),
              const Spacer(),
              TourAnchor(
                stop: TourStop.sos,
                child: SizedBox(width: 60, height: 60, child: ElevatedButton(onPressed: onSos, child: const Text('SOS'))),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  group('welcome redirect', () {
    test('only the app, signed out, and not seen yet', () {
      expect(shouldShowWelcome(isWeb: false, authenticated: false, welcomeSeen: false), isTrue);
      expect(shouldShowWelcome(isWeb: true, authenticated: false, welcomeSeen: false), isFalse);
      expect(shouldShowWelcome(isWeb: false, authenticated: true, welcomeSeen: false), isFalse);
      expect(shouldShowWelcome(isWeb: false, authenticated: false, welcomeSeen: true), isFalse);
    });

    test('a device whose storage cannot be read is not held on the welcome', () async {
      expect(await readWelcomeSeen(), isFalse);
      SharedPreferences.setMockInitialValues({OnboardingKeys.welcomeSeen: true});
      expect(await readWelcomeSeen(), isTrue);
    });
  });

  group('welcome screen', () {
    Future<ProviderContainer> pump(WidgetTester tester, {bool signedIn = false}) async {
      final api = ApiClient();
      final router = GoRouter(initialLocation: '/welcome', routes: [
        GoRoute(path: '/welcome', builder: (_, __) => const WelcomeScreen()),
        GoRoute(path: '/login', builder: (_, __) => const Scaffold(body: Text('Sign in page'))),
        GoRoute(path: '/home', builder: (_, __) => const Scaffold(body: Text('Home page'))),
      ]);
      addTearDown(router.dispose);
      final container = ProviderContainer(overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith((ref) => signedIn ? _SignedIn(api) : _SignedOut(api)),
        welcomeSeenProvider.overrideWith((ref) => false),
      ]);
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
      ));
      await tester.pumpAndSettle();
      return container;
    }

    testWidgets('three pages, then Get started opens sign-in and is remembered', (tester) async {
      final container = await pump(tester);
      expect(find.text('Hi, this is Safe Circle'), findsOneWidget);
      expect(find.bySemanticsLabel('Page 1 of 3'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Your circle travels with you'), findsOneWidget);
      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();
      expect(find.text('Help is one tap away'), findsOneWidget);

      await tester.tap(find.text('Get started'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in page'), findsOneWidget);
      expect(container.read(welcomeSeenProvider), isTrue);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool(OnboardingKeys.welcomeSeen), isTrue);
    });

    testWidgets('Skip goes straight to sign-in', (tester) async {
      await pump(tester);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(find.text('Sign in page'), findsOneWidget);
    });

    testWidgets('opened again while signed in, it returns to the app', (tester) async {
      await pump(tester, signedIn: true);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      expect(find.text('Home page'), findsOneWidget);
    });
  });

  group('guided tour', () {
    late int sosTaps;

    Future<(ProviderContainer, GoRouter)> pump(WidgetTester tester) async {
      sosTaps = 0;
      final router = GoRouter(initialLocation: '/home', routes: [
        GoRoute(path: '/home', builder: (_, __) => _FakeHome(onSos: () => sosTaps++)),
        GoRoute(path: '/sos-countdown', builder: (_, __) => const Scaffold(body: Text('Countdown'))),
      ]);
      addTearDown(router.dispose);
      final container = ProviderContainer();
      addTearDown(container.dispose);
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          theme: AppTheme.light(),
          routerConfig: router,
          builder: (context, child) => TourHost(router: router, child: child!),
        ),
      ));
      await tester.pumpAndSettle();
      return (container, router);
    }

    Future<void> settle(WidgetTester tester) async {
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    testWidgets('walks the stops on screen in order and leaves out the rest', (tester) async {
      final (container, _) = await pump(tester);
      container.read(tourProvider.notifier).start();
      await settle(tester);

      // Home, SOS and Settings are on this screen; Trip, Circles, Places and Alerts are not.
      expect(find.text('This is Home'), findsOneWidget);
      expect(find.text('1 of 3'), findsOneWidget);
      expect(find.text('Back'), findsNothing);

      await tester.tap(find.text('Next'));
      await settle(tester);
      expect(find.text('SOS is always here'), findsOneWidget);

      await tester.tap(find.text('Back'));
      await settle(tester);
      expect(find.text('This is Home'), findsOneWidget);

      await tester.tap(find.text('Next'));
      await settle(tester);
      await tester.tap(find.text('Next'));
      await settle(tester);
      expect(find.text('Settings'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await settle(tester);
      expect(find.text('Skip tour'), findsNothing);
      expect(container.read(tourProvider), isFalse);
    });

    testWidgets('SOS stays tappable under the tour, and the tour ends when the page changes', (tester) async {
      final (container, router) = await pump(tester);
      container.read(tourProvider.notifier).start();
      await settle(tester);
      expect(find.text('This is Home'), findsOneWidget);

      // Taps elsewhere on the veil do nothing.
      await tester.tapAt(tester.getCenter(find.text('Gear')));
      await settle(tester);
      expect(find.text('This is Home'), findsOneWidget);

      await tester.tap(find.text('SOS'), warnIfMissed: false);
      expect(sosTaps, 1);

      router.push('/sos-countdown');
      await settle(tester);
      expect(find.text('Countdown'), findsOneWidget);
      expect(find.text('Skip tour'), findsNothing);
      expect(container.read(tourProvider), isFalse);
    });

    testWidgets('Skip tour closes it', (tester) async {
      final (container, _) = await pump(tester);
      container.read(tourProvider.notifier).start();
      await settle(tester);
      await tester.tap(find.text('Skip tour'));
      await settle(tester);
      expect(find.text('This is Home'), findsNothing);
      expect(container.read(tourProvider), isFalse);
    });

    testWidgets('never starts while a trip is open', (tester) async {
      final (container, _) = await pump(tester);
      container.read(activeTripProvider.notifier).state = {'id': 't1'};
      container.read(tourProvider.notifier).start();
      await settle(tester);
      expect(find.text('Skip tour'), findsNothing);
      expect(container.read(tourProvider), isFalse);
    });

    test('starts by itself once per device', () async {
      final first = TourController();
      await first.startIfNew();
      expect(first.state, isTrue);
      final second = TourController();
      await second.startIfNew();
      expect(second.state, isFalse);
      first.dispose();
      second.dispose();
    });
  });
}
