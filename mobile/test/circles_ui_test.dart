import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/providers/family_providers.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/features/circle/circle_dialogs.dart';
import 'package:safecircle/features/circle/circle_screen.dart';
import 'package:safecircle/features/trip/live_trip_screen.dart';
import 'package:safecircle/features/trip/trip_circle_picker.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _host(WidgetTester tester, Widget child, {List<Override> overrides = const []}) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: overrides,
      child: MaterialApp(theme: AppTheme.light(), home: Scaffold(body: child)),
    ),
  );
  await tester.pump();
}

Map<String, dynamic> _circle(String id, String name, {List<Map<String, dynamic>> others = const [], List<Map<String, dynamic>> emailOnly = const []}) => {
      'id': id,
      'name': name,
      'code': 'ABC234',
      'isOwner': true,
      'members': [
        {'userId': 'me', 'name': 'Ananya', 'isYou': true, 'isOwner': true},
        ...others,
      ],
      'emailOnly': emailOnly,
    };

final _mom = {'userId': 'u-mom', 'name': 'Mom', 'isYou': false, 'isOwner': false};
final _dad = {'userId': 'u-dad', 'name': 'Dad', 'isYou': false, 'isOwner': false};

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  group('join with code', () {
    testWidgets('shows the server message and stays open', (tester) async {
      String? sent;
      await _host(
        tester,
        Builder(
          builder: (context) => TextButton(
            onPressed: () => showJoinCodeDialog(
              context,
              join: (code) async {
                sent = code;
                throw ApiException(404, 'CIRCLE_CODE_NOT_FOUND', 'No circle matches that code. Check it and try again.');
              },
            ),
            child: const Text('open'),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'abc');
      await tester.tap(find.text('Join'));
      await tester.pump();
      expect(find.text('The code has 6 letters and numbers.'), findsOneWidget);
      expect(sent, isNull);

      await tester.enterText(find.byType(TextField), 'abc234');
      await tester.tap(find.text('Join'));
      await tester.pumpAndSettle();
      expect(sent, 'ABC234');
      expect(find.text('No circle matches that code. Check it and try again.'), findsOneWidget);
      expect(find.text('Join with code'), findsOneWidget);
    });
  });

  group('start trip: share this trip with', () {
    Future<void> pick(WidgetTester tester, List<Map<String, dynamic>> circles, Set<String> selected) => _host(
          tester,
          TripCirclePicker(
            circles: circles,
            selected: selected,
            buddyId: null,
            showErrors: true,
            onSelectionChanged: (_) {},
            onBuddyChanged: (_) {},
            onOpenCircles: () {},
          ),
        );

    testWidgets('asks for a circle when none is selected', (tester) async {
      await pick(tester, [_circle('c1', 'Family', others: [_mom])], {});
      expect(find.text('Pick at least one circle.'), findsOneWidget);
      expect(find.text('Go to Circles'), findsOneWidget);
    });

    testWidgets('refuses circles that only have me in them', (tester) async {
      final handle = tester.ensureSemantics();
      await pick(tester, [_circle('c1', 'Just me'), _circle('c2', 'Family', others: [_mom])], {'c1'});
      expect(find.text('These circles only have you in them. Invite someone first.'), findsOneWidget);
      // One member is "1 member", not "1 members".
      expect(find.bySemanticsLabel(RegExp(r'^Just me, 1 member$')), findsOneWidget);
      expect(find.bySemanticsLabel(RegExp(r'^Family, 2 members$')), findsOneWidget);
      handle.dispose();
    });

    testWidgets('counts each person once across circles, email-only included', (tester) async {
      final circles = [
        _circle('c1', 'Family', others: [_mom, _dad], emailOnly: [
          {'id': 'e1', 'name': 'Aunt', 'relationship': 'Aunt'},
        ]),
        _circle('c2', 'Home', others: [_dad]),
      ];
      await pick(tester, circles, {'c1', 'c2'});
      expect(find.text('3 people will follow this trip'), findsOneWidget);
      expect(find.text('If you press SOS, everyone in all your circles is alerted.'), findsOneWidget);
      expect(find.text('Pick at least one circle.'), findsNothing);
      await tester.tap(find.text('3 people will follow this trip'));
      await tester.pump();
      expect(find.text('Aunt (email only), Dad, Mom'), findsOneWidget);
    });

    testWidgets('selects the circles of the last trip, saved on this device', (tester) async {
      SharedPreferences.setMockInitialValues({
        'tripCircles:u1': ['c2', 'gone'],
      });
      final selected = await loadDefaultCircles('u1', ['c1', 'c2']);
      expect(selected, {'c2'});
      await pick(tester, [_circle('c1', 'Family', others: [_mom]), _circle('c2', 'Home', others: [_dad])], selected);
      final chips = tester.widgetList<FilterChip>(find.byType(FilterChip)).toList();
      expect([for (final c in chips) c.selected], [false, true]);
    });

    test('selects every circle the first time, or when the saved ones are gone', () async {
      SharedPreferences.setMockInitialValues({});
      expect(await loadDefaultCircles('u1', ['c1', 'c2']), {'c1', 'c2'});
      SharedPreferences.setMockInitialValues({
        'tripCircles:u1': ['gone'],
      });
      expect(await loadDefaultCircles('u1', ['c1', 'c2']), {'c1', 'c2'});
      await saveTripCircles('u1', {'c1'});
      expect(await loadDefaultCircles('u1', ['c1', 'c2']), {'c1'});
    });
  });

  testWidgets('contacts: empty state explains and offers both ways in', (tester) async {
    await _host(
      tester,
      const ContactsTab(),
      overrides: [contactsDirectoryProvider.overrideWith((ref) async => <Map<String, dynamic>>[])],
    );
    await tester.pump();
    expect(find.text('People appear here when you share a circle with them.'), findsOneWidget);
    expect(find.text('New circle'), findsOneWidget);
    expect(find.text('Join with code'), findsOneWidget);
  });

  test('live trip says who it is shared with', () {
    final circles = [_circle('c1', 'Family'), _circle('c2', 'Home')];
    expect(sharedWithText(circleIds: ['c1'], circles: circles, status: 'active'), 'Shared with: Family');
    expect(sharedWithText(circleIds: ['c1'], circles: circles, status: 'sos'), 'Shared with: All your circles');
    expect(sharedWithText(circleIds: ['c1', 'c2'], circles: circles, status: 'active'), 'Shared with: All your circles');
    expect(sharedWithText(circleIds: const [], circles: circles, status: 'active'), isNull);
    // An old or odd circle entry must never break the live trip screen.
    expect(sharedWithText(circleIds: ['c1'], circles: [{'_id': 'c1', 'name': 'Old'}], status: 'active'), 'Shared with: 1 circle');
  });
}
