import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/providers/app_providers.dart' show NavSide;
import 'package:safecircle/core/widgets/app_bottom_bar.dart';
import 'package:safecircle/core/widgets/nav_pill_room.dart';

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

  Future<GoRouter> pump(
    WidgetTester tester, {
    required bool signedIn,
    required VoidCallback onBlocked,
    NavSide side = NavSide.bottom,
  }) async {
    final router = GoRouter(
      initialLocation: '/home',
      routes: [
        GoRoute(path: '/home', builder: (_, __) => const Scaffold(body: Text('Home page'))),
        GoRoute(path: '/places', builder: (_, __) => const Scaffold(body: Text('Places page'))),
        GoRoute(path: '/sos-countdown', builder: (_, __) => _Countdown(onBlocked: onBlocked)),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(
      routerConfig: router,
      // As in the app: the pill fills the screen above the page and places itself.
      builder: (context, child) => Stack(
        children: [
          Positioned.fill(child: child!),
          Positioned.fill(
            child: ListenableBuilder(
              listenable: router.routerDelegate,
              builder: (context, _) {
                final config = router.routerDelegate.currentConfiguration;
                final path = config.lastOrNull?.matchedLocation ?? config.uri.path;
                return AppBottomBar(path: path, signedIn: signedIn, tripActive: false, router: router, side: side);
              },
            ),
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

  testWidgets('sliding a finger along the pill opens the tab it lets go on', (tester) async {
    await pump(tester, signedIn: true, onBlocked: () {});
    final from = tester.getCenter(find.bySemanticsLabel('Home'));
    final to = tester.getCenter(find.bySemanticsLabel('Places'));
    await tester.dragFrom(from, to - from);
    await tester.pumpAndSettle();
    expect(find.text('Places page'), findsOneWidget);
  });

  testWidgets('a slide that starts on SOS never sends one', (tester) async {
    await pump(tester, signedIn: true, onBlocked: () {});
    final sos = tester.getCenter(find.bySemanticsLabel('Send SOS alert to your circle'));
    final places = tester.getCenter(find.bySemanticsLabel('Places'));
    await tester.dragFrom(sos, places - sos);
    await tester.pumpAndSettle();
    expect(find.text('Countdown'), findsNothing);
    expect(find.text('Places page'), findsOneWidget);
  });

  for (final side in [NavSide.left, NavSide.right]) {
    testWidgets('${side.name} side: an upright pill on that edge, with SOS at its foot', (tester) async {
      await pump(tester, signedIn: true, onBlocked: () {}, side: side);
      final screen = tester.getSize(find.byType(MaterialApp));
      final home = tester.getCenter(find.bySemanticsLabel('Home'));
      final places = tester.getCenter(find.bySemanticsLabel('Places'));
      final sos = tester.getCenter(find.bySemanticsLabel('Send SOS alert to your circle'));
      expect(places.dx, moreOrLessEquals(home.dx));
      expect(places.dy, greaterThan(home.dy));
      expect(sos.dy, greaterThan(places.dy));
      expect(side == NavSide.left ? home.dx < screen.width / 2 : home.dx > screen.width / 2, isTrue);

      // Sliding down the pill works here too.
      await tester.dragFrom(home, places - home);
      await tester.pumpAndSettle();
      expect(find.text('Places page'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Send SOS alert to your circle'));
      await tester.pumpAndSettle();
      expect(find.text('Countdown'), findsOneWidget);
    });
  }

  test('across the bottom the page ends above the pill; upright it keeps its full size', () {
    expect(NavPill.pageInsets(NavSide.bottom, 20).bottom, greaterThan(NavPill.barHeight + 20));
    expect(NavPill.sideZone(NavSide.bottom, const Size(390, 844), EdgeInsets.zero), isNull);
    for (final side in [NavSide.left, NavSide.right]) {
      expect(NavPill.pageInsets(side, 20), EdgeInsets.zero);
      final zone = NavPill.sideZone(side, const Size(390, 844), const EdgeInsets.only(bottom: 20))!;
      expect(zone.height, moreOrLessEquals(NavPill.railHeight));
      expect(zone.bottom, lessThan(844));
      expect(zone.width, greaterThan(NavPill.railWidth));
      expect(side == NavSide.left ? zone.left : zone.right, side == NavSide.left ? 0 : 390);
    }
  });

  group('side mode: only the items level with the pill step aside', () {
    Future<void> pumpList(WidgetTester tester, {required Rect? zone, required bool onLeft}) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: NavPillZone(
          zoneAt: (_) => zone,
          dock: ValueNotifier<double?>(null),
          onLeft: onLeft,
          child: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(16),
              children: roomForPill([
                for (var i = 0; i < 8; i++)
                  Container(key: ValueKey('card$i'), height: 120, margin: const EdgeInsets.only(bottom: 12), color: Colors.white),
              ]),
            ),
          ),
        ),
      ));
      await tester.pumpAndSettle();
    }

    final zone = NavPill.sideZone(NavSide.right, const Size(390, 844), EdgeInsets.zero)!;

    testWidgets('a card beside the pill moves clear of it, keeping its height; cards above stay full width',
        (tester) async {
      await pumpList(tester, zone: zone, onLeft: false);
      final top = tester.getRect(find.byKey(const ValueKey('card0')));
      expect(top.left, 16);
      expect(top.right, 374);
      final beside = tester.getRect(find.byKey(const ValueKey('card5')));
      expect(beside.bottom > zone.top && beside.top < zone.bottom, isTrue);
      expect(beside.left, 16);
      expect(beside.right, lessThanOrEqualTo(zone.left));
      expect(beside.height, 132);
    });

    testWidgets('on the left the card moves right', (tester) async {
      final left = NavPill.sideZone(NavSide.left, const Size(390, 844), EdgeInsets.zero)!;
      await pumpList(tester, zone: left, onLeft: true);
      final beside = tester.getRect(find.byKey(const ValueKey('card5')));
      expect(beside.left, greaterThanOrEqualTo(left.right));
      expect(beside.right, 374);
    });

    testWidgets('scrolling a card up past the pill gives it back its full width', (tester) async {
      await pumpList(tester, zone: zone, onLeft: false);
      expect(tester.getRect(find.byKey(const ValueKey('card3'))).right, lessThanOrEqualTo(zone.left));
      await tester.drag(find.byType(ListView), const Offset(0, -300));
      await tester.pumpAndSettle();
      final card = tester.getRect(find.byKey(const ValueKey('card3')));
      expect(card.bottom, lessThan(zone.top));
      expect(card.right, 374);
    });

    testWidgets('a card that only grazes the top of the pill stays put; the next one moves', (tester) async {
      // card3 spans 412 to 544 with its gap, so it touches this zone by only 6 px.
      const grazed = Rect.fromLTRB(300, 538, 390, 844);
      await pumpList(tester, zone: grazed, onLeft: false);
      expect(tester.getRect(find.byKey(const ValueKey('card2'))).right, 374);
      expect(tester.getRect(find.byKey(const ValueKey('card3'))).right, 374);
      expect(tester.getRect(find.byKey(const ValueKey('card4'))).right, lessThanOrEqualTo(grazed.left));
    });

    test('the pill rests low, rises level with the live map, and stops under the header', () {
      const screen = Size(390, 844);
      const padding = EdgeInsets.only(top: 24, bottom: 20);
      final rest = NavPill.sideTop(screen, padding, null);
      expect(rest + NavPill.railHeight, 844 - NavPill.sideOffset(20));
      expect(NavPill.sideTop(screen, padding, 440), 440);
      expect(NavPill.sideTop(screen, padding, -200), NavPill.minSideTop(padding));
      expect(NavPill.sideTop(screen, padding, 900), rest);
    });

    testWidgets('across the bottom nothing moves', (tester) async {
      await pumpList(tester, zone: null, onLeft: false);
      expect(tester.getRect(find.byKey(const ValueKey('card5'))).right, 374);
    });
  });
}
