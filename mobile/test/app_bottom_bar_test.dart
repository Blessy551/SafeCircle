import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/widgets/app_bottom_bar.dart';

/// Stands in for the SOS countdown: Back is refused while it runs.
class _Countdown extends StatelessWidget {
  final VoidCallback onBlocked;

  const _Countdown({required this.onBlocked});

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) onBlocked();
      },
      child: const Scaffold(body: Text('Countdown')),
    );
  }
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  test('each path lights the right tab', () {
    expect(barTabFor('/home'), BarTab.home);
    expect(barTabFor('/live-trip'), BarTab.trip);
    expect(barTabFor('/circle/c1'), BarTab.circles);
    expect(barTabFor('/following'), BarTab.circles);
    expect(barTabFor('/places'), BarTab.places);
    expect(barTabFor('/settings'), isNull);
  });

  Future<GoRouter> pump(WidgetTester tester, {required bool signedIn, required VoidCallback onBlocked}) async {
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(path: '/home', builder: (_, __) => const Scaffold(body: Text('Home page'))),
        GoRoute(path: '/places', builder: (_, __) => const Scaffold(body: Text('Places page'))),
        GoRoute(path: '/welcome', builder: (_, __) => const Scaffold(body: Text('Welcome page'))),
        GoRoute(path: '/sos-countdown', builder: (_, __) => _Countdown(onBlocked: onBlocked)),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      builder: (context, child) => Column(
        children: [
          Expanded(child: child!),
          ListenableBuilder(
            listenable: router.routerDelegate,
            builder: (context, _) {
              final config = router.routerDelegate.currentConfiguration;
              final path = config.lastOrNull?.matchedLocation ?? config.uri.path;
              return AppBottomBar(path: path, signedIn: signedIn, tripActive: false, router: router);
            },
          ),
        ],
      ),
    ));
    await tester.pumpAndSettle();
    return router;
  }

  testWidgets('signed in: SOS in the bar opens the countdown, and tabs cannot leave it', (tester) async {
    var blocked = 0;
    await pump(tester, signedIn: true, onBlocked: () => blocked++);
    await tester.tap(find.bySemanticsLabel('Send SOS alert to your circle'));
    await tester.pumpAndSettle();
    expect(find.text('Countdown'), findsOneWidget);
    // While the countdown runs the bar offers Call 112, not a second SOS.
    expect(find.bySemanticsLabel('Call 112, the emergency number'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Places'));
    await tester.pumpAndSettle();
    expect(find.text('Countdown'), findsOneWidget);
    expect(find.text('Places page'), findsNothing);
    expect(blocked, 1);
  });

  testWidgets('signed out: the bar offers Call 112', (tester) async {
    await pump(tester, signedIn: false, onBlocked: () {});
    expect(find.bySemanticsLabel('Call 112, the emergency number'), findsOneWidget);
    expect(find.bySemanticsLabel('Send SOS alert to your circle'), findsNothing);
  });

  testWidgets('welcome pages show only the emergency circle, no tabs', (tester) async {
    for (final signedIn in [false, true]) {
      final router = await pump(tester, signedIn: signedIn, onBlocked: () {});
      router.go('/welcome');
      await tester.pumpAndSettle();
      for (final tab in ['Home', 'Trip', 'Circles', 'Places']) {
        expect(find.bySemanticsLabel(tab), findsNothing, reason: tab);
      }
      expect(
        find.bySemanticsLabel(signedIn ? 'Send SOS alert to your circle' : 'Call 112, the emergency number'),
        findsOneWidget,
      );
    }
  });
}
