import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/features/sos/sos_countdown_screen.dart';
import 'package:safecircle/main.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/permissions/trip_permissions.dart';
import 'package:safecircle/services/shake/shake_service.dart';
import 'package:safecircle/services/trip_socket/trip_socket.dart';

/// A server where trip t1 has already ended, so an SOS on it opens emergency trip t2.
class _FakeApi extends ApiClient {
  final sosBodies = <Map<String, dynamic>?>[];

  @override
  String? get accessToken => 'test';

  @override
  bool get isAuthenticated => true;

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    if (path.endsWith('/sos')) sosBodies.add(body);
    return switch (path) {
      '/trips/t1/sos' => {'trip': _trip('t2', 'sos')},
      '/trips' => {'trips': [_trip('t2', 'sos')]},
      '/circles' => {'circles': <Object>[]},
      '/family/status' => {'people': <Object>[]},
      '/notifications' => {'notifications': <Object>[], 'unread': 0},
      _ => <String, dynamic>{},
    };
  }
}

Map<String, dynamic> _trip(String id, String status) => {
      '_id': id,
      'status': status,
      'isDemo': true, // Keeps the device's GPS out of the test.
      if (status == 'sos') 'emergencySosId': 'e1',
      'destination': {'lat': 12.97, 'lng': 77.59, 'label': 'Library'},
      'expectedArrival': DateTime.now().add(const Duration(minutes: 25)).toUtc().toIso8601String(),
      'shareLinks': <Map<String, dynamic>>[],
      'contacts': <Map<String, dynamic>>[],
    };

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api) {
    state = const AuthState(loading: false, authenticated: true, user: {'name': 'Ananya', 'hasSafePin': true});
  }
}

class _FakeShake extends ShakeService {
  void Function()? onShake;

  @override
  void start({required double thresholdG, required void Function() onShakeDetected}) => onShake = onShakeDetected;

  @override
  void stop() => onShake = null;
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<ProviderContainer> _open(WidgetTester tester, _FakeShake shake) async {
  tester.view.physicalSize = const Size(1366, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final api = _FakeApi();
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith((ref) => _SignedIn(api)),
        permissionGatewayProvider.overrideWithValue(null),
        shakeServiceProvider.overrideWithValue(shake),
        activeTripProvider.overrideWith((ref) => _trip('t1', 'active')),
      ],
      child: const SafeCircleApp(),
    ),
  );
  await _settle(tester);
  return ProviderScope.containerOf(tester.element(find.byType(Navigator).first));
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 9));
}

void main() {
  testWidgets('shaking again during a countdown does not start a second one', (tester) async {
    final shake = _FakeShake();
    await _open(tester, shake);

    shake.onShake!();
    await _settle(tester);
    shake.onShake!();
    await _settle(tester);

    expect(find.byType(SosCountdownScreen, skipOffstage: false), findsOneWidget);
    await _close(tester);
  });

  testWidgets('an SOS on an ended trip follows the emergency trip the server opened', (tester) async {
    final shake = _FakeShake();
    final container = await _open(tester, shake);

    shake.onShake!();
    await _settle(tester);
    await tester.tap(find.text('Send now'));
    // Sending waits up to 3 seconds for a location first.
    await tester.pump(const Duration(seconds: 4));
    await _settle(tester);

    expect(container.read(activeTripProvider)?['_id'], 't2');
    expect((container.read(apiClientProvider) as _FakeApi).sosBodies.single?['triggeredBy'], 'shake');
    await _close(tester);
  });

  testWidgets('when the server ends the trip, a newer open trip is picked up', (tester) async {
    final container = await _open(tester, _FakeShake());

    container.read(tripSocketProvider.notifier).showStatus('t1', 'expired');
    await _settle(tester);

    expect(container.read(activeTripProvider)?['_id'], 't2');
    await _close(tester);
  });
}
