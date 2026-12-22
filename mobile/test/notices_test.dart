import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/providers/family_providers.dart';
import 'package:safecircle/features/onboarding/onboarding_state.dart';
import 'package:safecircle/main.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends ApiClient {
  List<Map<String, dynamic>> notices = [];
  final paths = <String>[];

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    paths.add(path);
    return switch (path) {
      '/notifications' => {'notifications': notices, 'unread': notices.where((n) => n['read'] != true).length},
      '/me' => {'user': {'id': 'me', 'name': 'Mom', 'hasSafePin': true}},
      '/circles' => {'circles': <Object>[]},
      '/circles/invites' => {'invites': <Object>[]},
      '/contacts' => {'contacts': <Object>[]},
      '/family/status' => {'people': <Object>[]},
      '/trips' => {'trips': <Object>[]},
      _ => <String, dynamic>{},
    };
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api) {
    state = const AuthState(loading: false, authenticated: true, user: {'id': 'me', 'name': 'Mom', 'hasSafePin': true});
  }
}

Map<String, dynamic> _notice(String id, String kind, String text) => {
      'id': id, 'kind': kind, 'text': text, 'fromUserId': 'riya', 'tripId': 't1',
      'createdAt': DateTime.now().toUtc().toIso8601String(), 'read': false,
    };

Future<ProviderContainer> _open(WidgetTester tester, _Api api) async {
  SharedPreferences.setMockInitialValues({'perm.askedAtSignIn': true, OnboardingKeys.tourSeen: true});
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  final container = ProviderContainer(overrides: [
    apiClientProvider.overrideWithValue(api),
    authProvider.overrideWith((ref) => _SignedIn(api)),
  ]);
  addTearDown(container.dispose);
  await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const SafeCircleApp()));
  await tester.pump(const Duration(milliseconds: 500));
  return container;
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  testWidgets('a notice that arrives while the app is open shows a banner', (tester) async {
    final api = _Api();
    await _open(tester, api);
    api.notices = [_notice('1', 'trip_started', 'Riya started a trip to Library.')];
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('Riya started a trip to Library.'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('saving a setting does not swallow a notice or clear the list', (tester) async {
    final api = _Api()..notices = [_notice('1', 'arrived', 'Riya arrived safely at Library.')];
    final container = await _open(tester, api);
    expect(container.read(notificationsProvider).unread, 1);
    // Riya presses SOS; before the next poll this person saves their profile.
    api.notices = [_notice('2', 'sos', 'Riya pressed SOS. Call them now.'), ...api.notices];
    await container.read(authProvider.notifier).refreshMe();
    expect(container.read(notificationsProvider).items, isNotEmpty);
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    expect(find.text('Riya pressed SOS. Call them now.'), findsOneWidget);
    await _close(tester);
  });

  testWidgets('an SOS that is still on shows a banner as soon as the app opens', (tester) async {
    final api = _Api()
      ..notices = [
        _notice('1', 'sos', 'Riya pressed SOS. Call them now.'),
        _notice('2', 'arrived', 'Bhai arrived safely at Home.'),
      ];
    await _open(tester, api);
    expect(find.text('Riya pressed SOS. Call them now.'), findsOneWidget);
    expect(find.text('Bhai arrived safely at Home.'), findsNothing);
    await _close(tester);
  });

  testWidgets('View on a circle invitation opens the circles, not a person', (tester) async {
    final api = _Api();
    await _open(tester, api);
    api.notices = [_notice('1', 'circle_invite', 'Riya invited you to "Family".')];
    await tester.pump(const Duration(seconds: 15));
    await tester.pump();
    api.paths.clear();
    await tester.tap(find.text('View'));
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.paths.where((p) => p.startsWith('/family/people/')), isEmpty);
    await _close(tester);
  });
}
