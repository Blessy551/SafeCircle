import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/features/settings/settings_screen.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/api/token_store.dart';
import 'package:safecircle/services/outbox/outbox_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends ApiClient {
  _Api() : super(tokenStore: PrefsTokenStore());
  final signOuts = <Map<String, dynamic>>[];
  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    if (path == '/me/sign-out') signOuts.add(body!);
    return {'routes': <Object>[]};
  }
}

class _Outbox extends OutboxService {
  _Outbox(this.pendingSos) : super(_Api());
  bool pendingSos;
  var clears = 0;
  @override
  bool get hasPendingSos => pendingSos;
  @override
  Future<void> clear() async {
    clears++;
    pendingSos = false;
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api, {bool hasPin = false}) {
    state = AuthState(loading: false, authenticated: true, user: {'name': 'Riya', 'email': 'r@example.com', 'hasSafePin': hasPin});
  }
}

Future<(_Outbox, ProviderContainer)> _open(WidgetTester tester,
    {required bool pendingSos, bool onTrip = false, _Api? server}) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(900, 3000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = server ?? _Api();
  final outbox = _Outbox(pendingSos);
  final container = ProviderContainer(overrides: [
    apiClientProvider.overrideWithValue(api),
    outboxServiceProvider.overrideWithValue(outbox),
    authProvider.overrideWith((ref) => _SignedIn(api, hasPin: onTrip)),
    if (onTrip) activeTripProvider.overrideWith((ref) => {'_id': 't1', 'status': 'active'}),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(
    container: container,
    child: const MaterialApp(home: SettingsScreen()),
  ));
  await tester.pump(const Duration(milliseconds: 100));
  return (outbox, container);
}

Future<void> _tapSignOut(WidgetTester tester) async {
  final button = find.widgetWithText(OutlinedButton, 'Sign out');
  await tester.ensureVisible(button);
  await tester.tap(button);
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('with an unsent SOS, sign-out warns first; staying keeps everything', (tester) async {
    final (outbox, container) = await _open(tester, pendingSos: true);
    await _tapSignOut(tester);
    expect(find.text('An SOS is still waiting to send. Signing out cancels it.'), findsOneWidget);
    await tester.tap(find.text('Stay signed in'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(outbox.clears, 0);
    expect(container.read(authProvider).authenticated, isTrue);

    await _tapSignOut(tester);
    await tester.tap(find.widgetWithText(TextButton, 'Sign out'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(outbox.clears, 1);
    expect(container.read(authProvider).authenticated, isFalse);
  });

  testWidgets('with nothing unsent, sign-out clears the outbox without asking', (tester) async {
    final (outbox, container) = await _open(tester, pendingSos: false);
    await _tapSignOut(tester);
    expect(find.byType(AlertDialog), findsNothing);
    expect(outbox.clears, 1);
    expect(container.read(authProvider).authenticated, isFalse);
  });

  testWidgets('during a trip, sign-out needs the PIN, which the server checks', (tester) async {
    final api = _Api();
    final (outbox, container) = await _open(tester, pendingSos: false, onTrip: true, server: api);
    await _tapSignOut(tester);
    expect(find.text('Enter your PIN to sign out'), findsOneWidget);
    await tester.tap(find.text('Stay signed in'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.signOuts, isEmpty);
    expect(outbox.clears, 0);
    expect(container.read(authProvider).authenticated, isTrue);

    await _tapSignOut(tester);
    await tester.enterText(find.byType(TextField).last, '1357');
    await tester.tap(find.widgetWithText(ElevatedButton, 'Sign out'));
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 200));
    }
    expect(api.signOuts.single['pin'], '1357');
    expect(outbox.clears, 1);
    expect(container.read(authProvider).authenticated, isFalse);
  });
}
