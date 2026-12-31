import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/providers/family_providers.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:safecircle/services/outbox/outbox_service.dart';
import 'package:safecircle/core/widgets/circle_widgets.dart';
import 'package:safecircle/core/widgets/empty_state.dart';
import 'package:safecircle/core/widgets/sos_button.dart';
import 'package:safecircle/features/checkin/checkin_panel.dart';
import 'package:safecircle/features/trip/start_trip_screen.dart';
import 'package:safecircle/features/trip/trip_status_card.dart';
import 'package:safecircle/services/trip_socket/trip_socket.dart';

class _Queue extends OutboxService {
  _Queue() : super(ApiClient());
  final entries = <OutboxEntry>[];
  @override
  Future<void> enqueue(OutboxEntry entry) async => entries.add(entry);
}

class _StalledSocket extends TripSocketNotifier {
  _StalledSocket(super.ref) {
    state = const TripSocketState(tripId: 't1', status: 'checkin_due', checkinStalled: true);
  }
}

class _HeartbeatApi extends ApiClient {
  Map<String, dynamic> answer = {};
  @override
  Future<Map<String, dynamic>> request(String method, String path,
          {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async =>
      answer;
}

Future<void> _host(WidgetTester tester, Widget child) async {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1.5;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: child)),
      ),
    ),
  );
}

/// Unmounts the tree so periodic timers and repeating animations stop.
Future<void> _teardown(WidgetTester tester) => tester.pumpWidget(const SizedBox());

Map<String, dynamic> _trip({String status = 'active', Duration eta = const Duration(minutes: 20)}) => {
      '_id': 't1',
      'status': status,
      'destination': {'lat': 1.0, 'lng': 2.0, 'label': 'Main library'},
      'note': 'Taking the 7:10 bus',
      'expectedArrival': DateTime.now().add(eta).toUtc().toIso8601String(),
    };

void main() {
  group('trip helpers', () {
    test('timeline step follows the server status', () {
      expect(tripStepFor('active'), 1);
      expect(tripStepFor('checkin_due'), 2);
      expect(tripStepFor('alert'), 2);
      expect(tripStepFor('arrived'), 3);
      expect(tripStatusText('sos'), 'SOS active');
    });

    test('countdown text', () {
      expect(etaCountdownText(const Duration(minutes: 12, seconds: 5)), '12:05 left');
      expect(etaCountdownText(const Duration(hours: 1, minutes: 3)), '1 h 03 min left');
      expect(etaCountdownText(const Duration(minutes: -7)), 'Arrival time passed 7 min ago');
    });

    test('a picked clock time is IST, and one that already passed means tomorrow', () {
      // A device clock in UTC: 16:30 UTC is 22:00 IST.
      final now = DateTime.utc(2026, 12, 6, 16, 30);
      expect(arrivalFor(const TimeOfDay(hour: 22, minute: 30), now), DateTime.utc(2026, 12, 6, 17, 0));
      expect(arrivalFor(const TimeOfDay(hour: 6, minute: 0), now), DateTime.utc(2026, 12, 7, 0, 30));
    });

    test('just after IST midnight, "today" is the IST date, not the UTC one', () {
      // 19:00 UTC on 6 Dec is 00:30 IST on 7 Dec. 1:00 AM means 30 minutes from now.
      final now = DateTime.utc(2026, 12, 6, 19, 0);
      expect(arrivalFor(const TimeOfDay(hour: 1, minute: 0), now), DateTime.utc(2026, 12, 6, 19, 30));
    });

    test('watching text counts people', () {
      expect(watchingText(1), '1 person watching');
      expect(watchingText(3), '3 people watching');
    });
  });

  testWidgets('status card shows trip details and ends the trip', (tester) async {
    var arrived = 0;
    await _host(
      tester,
      TripStatusCard(trip: _trip(), arrivedLabel: "I've arrived", onArrived: () async => arrived++),
    );

    expect(find.text('Main library'), findsOneWidget);
    expect(find.text('Taking the 7:10 bus'), findsOneWidget);
    expect(find.text('On trip'), findsOneWidget);
    expect(find.textContaining('left'), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('Trip progress: En route')), findsOneWidget);

    await tester.tap(find.text("I've arrived"));
    await tester.pump();
    expect(arrived, 1);
    await _teardown(tester);
  });

  testWidgets('status card copes with no destination and no arrival time', (tester) async {
    await _host(
      tester,
      TripStatusCard(
        trip: {'_id': 't1', 'status': 'active', 'destination': null, 'expectedArrival': null},
        arrivedLabel: "I'm safe, end trip",
        onArrived: () async {},
      ),
    );
    expect(find.text('No destination set'), findsOneWidget);
    expect(find.text('No arrival time'), findsOneWidget);
    expect(find.textContaining('left'), findsNothing);
    await _teardown(tester);
  });

  test('followers read only the status of a trip without a destination', () {
    final trip = {
      'statusLabel': 'On trip', 'open': true, 'hasDestination': false,
      'destination': {'lat': 0, 'lng': 0, 'label': 'No destination set'},
    };
    expect(tripStatusLine(trip), 'On trip');
    // A server from before this option does not send the flag.
    expect(tripStatusLine({...trip..remove('hasDestination'), 'destination': {'label': 'Library'}}), 'On trip to Library');
  });

  testWidgets('status card keeps the trip open and explains when ending fails', (tester) async {
    await _host(
      tester,
      TripStatusCard(
        trip: _trip(status: 'checkin_due'),
        arrivedLabel: "I've arrived",
        onArrived: () async => throw Exception('offline'),
      ),
    );
    expect(find.text('Check-in due'), findsOneWidget);
    await tester.tap(find.text("I've arrived"));
    await tester.pump();
    expect(find.textContaining('Could not end the trip'), findsOneWidget);
    await _teardown(tester);
  });

  testWidgets('check-in panel offers safe, more time and help', (tester) async {
    String? answer;
    await _host(tester, CheckinPanel(onHelp: (_) {}, onAnswered: (a) => answer = a, onSafe: () async => true));
    expect(find.text('Did you reach safely?'), findsOneWidget);
    expect(find.text("I'm safe"), findsOneWidget);
    expect(find.text('Need more time'), findsOneWidget);
    expect(find.text('I need help'), findsOneWidget);

    await tester.tap(find.text('Need more time'));
    await tester.pump();
    expect(answer, 'not_yet');
    await _teardown(tester);
  });

  testWidgets('check-in panel asks "Are you safe?" after a long stop on a trip with a destination', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [
        activeTripProvider.overrideWith((ref) => _trip(status: 'checkin_due')),
        tripSocketProvider.overrideWith((ref) => _StalledSocket(ref)),
      ],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(
        child: CheckinPanel(onHelp: (_) {}, onAnswered: (_) {}, onSafe: () async => true),
      ))),
    ));
    expect(find.text('Are you safe?'), findsOneWidget);
    expect(find.text('Did you reach safely?'), findsNothing);
    expect(find.textContaining('still on the way'), findsOneWidget);
    await _teardown(tester);
  });

  test('the heartbeat says which question is open, and the next question starts fresh', () async {
    final api = _HeartbeatApi();
    final c = ProviderContainer(overrides: [apiClientProvider.overrideWithValue(api)]);
    addTearDown(c.dispose);
    final socket = c.read(tripSocketProvider.notifier)..connect('t1');
    Future<bool> beat(Map<String, dynamic> answer) async {
      api.answer = answer;
      socket.beatNow();
      await pumpEventQueue();
      return c.read(tripSocketProvider).checkinStalled;
    }

    expect(await beat({'status': 'checkin_due', 'checkinStalled': true}), isTrue);
    expect(await beat({'status': 'active'}), isFalse);
    // A server from before this question does not send the flag.
    expect(await beat({'status': 'checkin_due'}), isFalse);
  });

  testWidgets('check-in countdown uses the time this trip allows', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [activeTripProvider.overrideWith((ref) => {..._trip(status: 'checkin_due'), 'checkinWindowMs': 60000})],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(
        child: CheckinPanel(onHelp: (_) {}, onAnswered: (_) {}, onSafe: () async => true),
      ))),
    ));
    expect(find.text('1:00'), findsOneWidget);
    await _teardown(tester);
  });

  testWidgets('check-in panel stops offering more time once both extensions are used', (tester) async {
    await tester.pumpWidget(ProviderScope(
      overrides: [extensionsUsedUpProvider.overrideWith((ref) => true)],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(
        child: CheckinPanel(onHelp: (_) {}, onAnswered: (_) {}, onSafe: () async => true),
      ))),
    ));
    expect(find.text('Need more time'), findsNothing);
    expect(find.textContaining('already asked for more time twice'), findsOneWidget);
    expect(find.text('I need help'), findsOneWidget);
    await _teardown(tester);
  });

  testWidgets('phone check-in has a reachable help action and reuses its queued id', (tester) async {
    tester.view.physicalSize = const Size(390, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final queue = _Queue();
    addTearDown(queue.dispose);
    String? observed;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        activeTripProvider.overrideWith((ref) => _trip(status: 'checkin_due')),
        outboxServiceProvider.overrideWithValue(queue),
      ],
      child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: CheckinPanel(
        onAnswered: (_) => fail('Help must not start a second countdown'),
        onSafe: () async => false,
        onHelp: (id) => observed = id,
      )))),
    ));
    await tester.ensureVisible(find.text('I need help'));
    await tester.tap(find.text('I need help'));
    await tester.pump();
    expect(queue.entries.single.payload['answer'], 'help');
    expect(observed, queue.entries.single.id);
    await _teardown(tester);
  });

  testWidgets('contact pill has a labeled remove button', (tester) async {
    var removed = false;
    await _host(
      tester,
      ContactPill(
        contact: const {'_id': 'c1', 'name': 'Meera Rao', 'role': 'responder'},
        onRemove: () => removed = true,
      ),
    );
    expect(find.text('MR'), findsOneWidget);
    expect(find.text('Responder'), findsOneWidget);
    await tester.tap(find.text('Remove'));
    expect(removed, isTrue);
  });

  testWidgets('empty state and watching badge render', (tester) async {
    await _host(
      tester,
      const Column(children: [EmptyState(title: 'No active trip. Start one above.'), WatchingBadge(count: 3)]),
    );
    expect(find.text('No active trip. Start one above.'), findsOneWidget);
    expect(find.text('3 people watching'), findsOneWidget);
  });

  testWidgets('SOS pulse runs, and stops under reduced motion', (tester) async {
    var pressed = 0;
    await _host(tester, SosButton(pulse: true, onPressed: () => pressed++));
    expect(tester.hasRunningAnimations, isTrue);
    await tester.tap(find.text('SOS'));
    expect(pressed, 1);
    await _teardown(tester);

    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await _host(tester, SosButton(pulse: true, onPressed: () {}));
    expect(tester.hasRunningAnimations, isFalse);
  });
}
