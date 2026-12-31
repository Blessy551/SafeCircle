import 'dart:async';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/providers/family_providers.dart';
import 'package:safecircle/features/onboarding/onboarding_state.dart';
import 'package:safecircle/features/settings/settings_screen.dart';
import 'package:safecircle/main.dart' as app;
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/api/token_store.dart';
import 'package:safecircle/services/outbox/outbox_service.dart';
import 'package:safecircle/services/push/push_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Api extends ApiClient {
  _Api({this.signedIn = true}) : super(tokenStore: PrefsTokenStore());
  bool signedIn;
  bool offline = false;
  final calls = <String>[];

  /// While set, /me/devices calls hang until it completes.
  Completer<void>? hold;

  @override
  bool get isAuthenticated => signedIn;

  @override
  Future<void> clearTokens() async {
    signedIn = false;
    await super.clearTokens();
  }

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    if (path == '/me/devices') {
      calls.add('$method ${body!['token']}');
      if (hold != null) await hold!.future;
      if (offline) throw ApiException(0, 'NETWORK', 'offline');
    }
    if (path == '/notifications') calls.add('poll');
    return {'routes': <Object>[], 'notifications': <Object>[], 'trips': <Object>[], 'people': <Object>[]};
  }

  Iterable<String> get devices => calls.where((c) => c != 'poll');
}

class _Messaging implements PushMessaging {
  bool failStart = false;
  bool offline = false;
  int minted = 0;
  String? _current;
  var deletes = 0;
  PushEvent? tap;
  final refresh = StreamController<String>.broadcast();
  final onScreen = StreamController<PushEvent>.broadcast();
  final openedTaps = StreamController<PushEvent>.broadcast();

  @override
  Future<void> start() async {
    if (failStart) throw StateError('no Play services');
  }

  @override
  Future<String?> getToken() async => _current ??= 'token-${++minted}';

  @override
  Future<void> deleteToken() async {
    deletes++;
    if (offline) throw StateError('offline');
    _current = null;
  }

  @override
  Stream<String> get tokenRefresh => refresh.stream;
  @override
  Stream<PushEvent> get received => onScreen.stream;
  @override
  Stream<PushEvent> get opened => openedTaps.stream;
  @override
  Future<PushEvent?> initialTap() async => tap;
}

class _Auth extends AuthNotifier {
  _Auth(super.api) {
    state = const AuthState(loading: false, authenticated: true, user: {'id': 'me', 'name': 'Riya', 'hasSafePin': true});
  }
}

class _Outbox extends OutboxService {
  _Outbox(super.api);
  @override
  bool get hasPendingSos => false;
  @override
  Future<void> clear() async {}
}

const _sos = {'kind': 'sos', 'fromUserId': 'mom', 'tripId': 't1', 'noticeId': 'n1'};

void main() {
  final network = StreamController<List<ConnectivityResult>>.broadcast();
  late _Api api;
  late _Messaging fcm;
  late PushService push;

  void setUpPush({bool signedIn = true}) {
    SharedPreferences.setMockInitialValues({'perm.askedAtSignIn': true, OnboardingKeys.tourSeen: true});
    api = _Api(signedIn: signedIn);
    fcm = _Messaging();
    push = PushService(api, fcm, connectivity: () => network.stream);
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  group('this phone on the server', () {
    TestWidgetsFlutterBinding.ensureInitialized();
    setUp(setUpPush);
    tearDown(() => push.dispose());

    test('is sent at start and again when Firebase changes the token', () async {
      await push.start();
      expect(api.devices, ['POST token-1']);
      fcm.refresh.add('token-new');
      await settle();
      expect(api.devices, ['POST token-1', 'POST token-new']);
      await push.sync();
      expect(api.devices, hasLength(2), reason: 'nothing changed');
    });

    test('is sent once the network returns if the first try failed', () async {
      api.offline = true;
      await push.start();
      api.offline = false;
      network.add([ConnectivityResult.none]);
      await settle();
      expect(api.devices, hasLength(1));
      network.add([ConnectivityResult.mobile]);
      await settle();
      expect(api.devices, ['POST token-1', 'POST token-1']);
    });

    test('an expired session ends the token on the phone; the next person gets a new one', () async {
      await push.start();
      push.onAuth(signedIn: true);
      await api.clearTokens();
      push.onAuth(signedIn: false);
      await push.sync();
      expect(fcm.deletes, 1);
      expect(api.devices, ['POST token-1']);
      api.signedIn = true;
      push.onAuth(signedIn: true);
      await push.sync();
      expect(api.devices.last, 'POST token-2');
    });

    test('a clean-up that failed offline is finished at the next start', () async {
      await push.start();
      fcm.offline = true;
      await api.clearTokens();
      push.onAuth(signedIn: false);
      await push.sync();
      push.dispose();
      final failed = fcm.deletes;
      expect(failed, greaterThan(0));

      fcm.offline = false;
      push = PushService(api, fcm, connectivity: () => network.stream);
      await push.start();
      expect(fcm.deletes, failed + 1);
      await push.sync();
      expect(fcm.deletes, failed + 1, reason: 'done');
    });

    test('nothing is sent or deleted for someone who never signed in', () async {
      api.signedIn = false;
      await push.start();
      expect(api.devices, isEmpty);
      expect(fcm.deletes, 0);
    });

    test('Firebase failing to start is caught', () async {
      fcm.failStart = true;
      await push.start();
      push
        ..onAuth(signedIn: false)
        ..forgetOnServer();
      await push.sync();
      expect(api.devices, isEmpty);
    });

    test('one tap opens one page, however often Firebase reports it', () async {
      fcm.tap = (id: 'm1', data: _sos);
      final taps = <Map<String, dynamic>>[];
      await push.start();
      push.taps.listen(taps.add);
      fcm.openedTaps.add((id: 'm1', data: _sos));
      await settle();
      expect(taps, [_sos]);
      push.dispose();
      // Reopened from Recents after Android ended the app: the same tap is still in the intent.
      push = PushService(api, fcm, connectivity: () => network.stream);
      push.taps.listen(taps.add);
      await push.start();
      await settle();
      expect(taps, hasLength(1));
    });
  });

  group('sign-out', () {
    Future<ProviderContainer> openSettings(WidgetTester tester) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer(overrides: [
        apiClientProvider.overrideWithValue(api),
        outboxServiceProvider.overrideWithValue(_Outbox(api)),
        authProvider.overrideWith((ref) => _Auth(api)),
        pushServiceProvider.overrideWithValue(push),
      ]);
      addTearDown(container.dispose);
      unawaited(push.start());
      await tester.pumpWidget(UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(home: SettingsScreen()),
      ));
      await tester.pump(const Duration(milliseconds: 100));
      return container;
    }

    Future<void> signOut(WidgetTester tester) async {
      final button = find.widgetWithText(OutlinedButton, 'Sign out');
      await tester.ensureVisible(button);
      await tester.tap(button);
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('removes this phone on the server', (tester) async {
      setUpPush();
      final container = await openSettings(tester);
      await signOut(tester);
      expect(api.devices.last, 'DELETE token-1');
      expect(container.read(authProvider).authenticated, isFalse);
      push.dispose();
    });

    testWidgets('works when that request fails, and does not wait for it', (tester) async {
      setUpPush();
      final container = await openSettings(tester);
      final hold = api.hold = Completer<void>();
      api.offline = true;
      await signOut(tester);
      expect(api.devices.last, 'DELETE token-1');
      expect(container.read(authProvider).authenticated, isFalse, reason: 'the request is still hanging');
      hold.complete();
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      push.dispose();
    });
  });

  group('where a tap goes', () {
    Future<GoRouter> open(WidgetTester tester, String at) async {
      Widget page(String name) => Scaffold(body: Text(name));
      final router = GoRouter(initialLocation: at, routes: [
        for (final p in ['/home', '/login', '/circle', '/live-trip', '/sos-countdown', '/checkin', '/fake-call'])
          GoRoute(path: p, builder: (_, __) => page(p)),
        GoRoute(path: '/family/person/:id', builder: (_, s) => page('/family/person/${s.pathParameters['id']}')),
      ]);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      return router;
    }

    const signedIn = AuthState(loading: false, authenticated: true, user: {'id': 'me'});
    const signedOut = AuthState(loading: false);

    for (final (name, data, auth, page) in [
      ('an SOS opens the person', _sos, signedIn, '/family/person/mom'),
      ('a push about my own trip opens my trip', {'kind': 'own_trip', 'fromUserId': 'me', 'tripId': 't1'}, signedIn, '/live-trip'),
      ('an invite opens the circles', {'kind': 'circle_invite', 'fromUserId': 'mom', 'tripId': ''}, signedIn, '/circle'),
      ('signed out goes to sign-in', _sos, signedOut, '/login'),
      ('data without a sender stays where it is', <String, dynamic>{}, signedIn, '/home'),
    ]) {
      testWidgets(name, (tester) async {
        final router = await open(tester, '/home');
        openPush(router, data, auth);
        await tester.pumpAndSettle();
        expect(find.text(page), findsOneWidget);
      });
    }

    for (final path in ['/sos-countdown', '/checkin', '/fake-call']) {
      testWidgets('$path is never replaced, also when it was pushed over Home', (tester) async {
        final router = await open(tester, '/home');
        unawaited(router.push(path));
        await tester.pumpAndSettle();
        openPush(router, _sos, signedIn);
        openPush(router, _sos, signedOut);
        await tester.pumpAndSettle();
        expect(find.text(path), findsOneWidget);
      });
    }
  });

  testWidgets('a push while the app is on screen polls at once; a tap from before the start still opens', (tester) async {
    setUpPush();
    fcm.tap = (id: 'm2', data: {'kind': 'own_trip', 'fromUserId': 'me', 'tripId': 't1'});
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    final container = ProviderContainer(overrides: [
      apiClientProvider.overrideWithValue(api),
      authProvider.overrideWith((ref) => _Auth(api)),
      pushServiceProvider.overrideWithValue(push),
    ]);
    addTearDown(container.dispose);
    unawaited(push.start());
    await tester.pumpWidget(UncontrolledProviderScope(container: container, child: const app.SafeCircleApp()));
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 500));
    final router = GoRouter.of(tester.element(find.byType(Scaffold).first));
    expect(router.routerDelegate.currentConfiguration.uri.path, '/live-trip');

    final before = api.calls.where((c) => c == 'poll').length;
    fcm.onScreen.add((id: 'm3', data: _sos));
    await tester.pump(const Duration(milliseconds: 10));
    expect(api.calls.where((c) => c == 'poll').length, before + 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
    push.dispose();
  });

  testWidgets('main() reaches the first screen when Firebase cannot start', (tester) async {
    SharedPreferences.setMockInitialValues({OnboardingKeys.welcomeSeen: true});
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('plugins.flutter.io/path_provider'), (_) async => '.dart_tool/push_test');
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity_status'), (_) async => null);
    // Firebase itself has no handler here, so starting it fails like on a phone without Play services.
    await tester.runAsync(() => app.main().timeout(const Duration(seconds: 30)));
    await tester.pump(const Duration(seconds: 1));
    expect(find.byType(app.SafeCircleApp), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
