import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/navigation/go_home.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/features/sos/sos_countdown_screen.dart';
import 'package:safecircle/services/api/api_client.dart';

class _FakeApi extends ApiClient {
  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    if (path == '/me/sos/cancel') return {'cancelled': true};
    return {};
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api) {
    state = const AuthState(loading: false, authenticated: true, user: {'name': 'Ananya', 'hasSafePin': true});
  }
}

Future<GoRouter> _openCountdownWithNoStack(WidgetTester tester) async {
  final api = _FakeApi();
  // initialLocation is the same as arriving with context.go: nothing underneath to pop.
  final router = GoRouter(initialLocation: '/sos-countdown', routes: [
    GoRoute(path: '/home', builder: (_, __) => const Scaffold(body: Text('HOME'))),
    GoRoute(path: '/sos-countdown', builder: (_, __) => const SosCountdownScreen()),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      apiClientProvider.overrideWithValue(api),
      authProvider.overrideWith((ref) => _SignedIn(api)),
    ],
    child: MaterialApp.router(theme: AppTheme.light(), routerConfig: router),
  ));
  await tester.pump();
  await tester.tap(find.text('Cancel'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), '1234');
  await tester.tap(find.text('Cancel SOS'));
  await tester.pumpAndSettle();
  expect(find.text('SOS cancelled.'), findsOneWidget);
  return router;
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('Back on a finished SOS opened with go lands on /home without a GoError', (tester) async {
    final router = await _openCountdownWithNoStack(tester);
    await tester.tap(find.byType(BackHomeButton));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
    expect(find.text('HOME'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('system back on a finished SOS also goes Home', (tester) async {
    final router = await _openCountdownWithNoStack(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(router.routerDelegate.currentConfiguration.uri.path, '/home');
    await tester.pumpWidget(const SizedBox());
  });
}
