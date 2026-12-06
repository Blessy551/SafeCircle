import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/features/landing/landing_screen.dart';

Future<void> _pump(WidgetTester tester, Size size, {bool reduceMotion = false}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  if (reduceMotion) {
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  }
  await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: LandingScreen())));
}

/// Advances time in frame-sized steps so delayed animations start and finish.
Future<void> _run(WidgetTester tester, Duration total) async {
  for (var t = Duration.zero; t < total; t += const Duration(milliseconds: 50)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

/// Opacity of the nearest reveal wrapper above the given text.
double _opacity(WidgetTester tester, String text) {
  final fade = tester.widget<FadeTransition>(
    find.ancestor(of: find.text(text, skipOffstage: false), matching: find.byType(FadeTransition)).first,
  );
  return fade.opacity.value;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  for (final size in const [Size(1440, 900), Size(390, 844)]) {
    testWidgets('landing renders all sections at ${size.width.toInt()}px', (tester) async {
      await _pump(tester, size);
      await _run(tester, const Duration(seconds: 1));
      expect(find.text('Get there together.'), findsOneWidget);
      expect(find.text('Start a trip'), findsWidgets);
      for (final t in [
        'Share with your circle',
        'Check in safely',
        'Trip sharing',
        'Trusted circle',
        'Safety check-in',
        'SOS alert',
        'Nearby places',
        'Shake-to-SOS',
        'Your circle. Your journey.',
      ]) {
        expect(find.text(t, skipOffstage: false), findsOneWidget, reason: t);
      }
      expect(find.textContaining('Admin', skipOffstage: false), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('hero animates in on load, features reveal on scroll', (tester) async {
    await _pump(tester, const Size(1440, 900));
    expect(_opacity(tester, 'Get there together.'), 0);

    await _run(tester, const Duration(seconds: 1));
    expect(_opacity(tester, 'Get there together.'), 1);
    expect(_opacity(tester, 'Shake-to-SOS'), 0);

    await tester.tap(find.text('Features').first);
    await tester.pump();
    await _run(tester, const Duration(seconds: 2));
    expect(_opacity(tester, 'Shake-to-SOS'), 1);
  });

  testWidgets('reduced motion shows everything without animating', (tester) async {
    await _pump(tester, const Size(1440, 900), reduceMotion: true);
    await tester.pump();
    expect(_opacity(tester, 'Get there together.'), 1);
    expect(_opacity(tester, 'Shake-to-SOS'), 1);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
