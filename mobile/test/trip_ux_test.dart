import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/core/widgets/circle_widgets.dart';
import 'package:safecircle/core/widgets/empty_state.dart';
import 'package:safecircle/core/widgets/sos_button.dart';
import 'package:safecircle/features/checkin/checkin_panel.dart';
import 'package:safecircle/features/circle/contact_form.dart';
import 'package:safecircle/features/trip/start_trip_screen.dart';
import 'package:safecircle/features/trip/trip_status_card.dart';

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

    test('contact validators match the server rules', () {
      expect(validateContactName(' '), isNotNull);
      expect(validateRelationship('Mother'), isNull);
      expect(validateEmail('mom@example'), isNotNull);
      expect(validateEmail('mom@example.com'), isNull);
      expect(validatePhone('12345'), isNotNull);
      expect(validatePhone('+91 98000 00001'), isNull);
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
    await _host(tester, CheckinPanel(onAnswered: (a) => answer = a, onSafe: () async => true));
    expect(find.text('Did you reach safely?'), findsOneWidget);
    expect(find.text("I'm safe"), findsOneWidget);
    expect(find.text('Need more time'), findsOneWidget);
    expect(find.text('I need help'), findsOneWidget);

    await tester.tap(find.text('Need more time'));
    await tester.pump();
    expect(answer, 'not_yet');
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

  testWidgets('contact form shows inline errors and does not submit', (tester) async {
    var submitted = false;
    await _host(tester, ContactForm(onSubmit: (_) async => submitted = true));
    await tester.tap(find.text('Add to circle'));
    await tester.pump();
    expect(find.text('Enter a name.'), findsOneWidget);
    expect(find.text('Enter an email so they get alerts.'), findsOneWidget);
    expect(submitted, isFalse);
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

  test('familyNames lists everyone else in the family once', () {
    final groups = [
      {
        'members': [
          {'userId': 'a', 'name': 'Akhila', 'isYou': false},
          {'userId': 'me', 'name': 'Blessy', 'isYou': true},
        ],
      },
      {
        'members': [
          {'userId': 'a', 'name': 'Akhila', 'isYou': false},
          {'userId': 's', 'name': 'Shritan', 'isYou': false},
        ],
      },
    ];
    expect(familyNames(groups), ['Akhila', 'Shritan']);
  });
}
