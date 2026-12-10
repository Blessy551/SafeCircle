import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/core/theme/app_theme.dart';
import 'package:safecircle/core/widgets/pin_gate_dialog.dart';
import 'package:safecircle/features/family/family_person_screen.dart';
import 'package:safecircle/features/sos/sos_countdown_screen.dart';
import 'package:safecircle/services/api/api_client.dart';

/// Answers each path with a canned body, or throws the [ApiException] given for it.
class _FakeApi extends ApiClient {
  final Map<String, Object> answers;
  final calls = <String>[];

  _FakeApi(this.answers);

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    calls.add('$method $path ${body ?? ''}'.trim());
    final answer = answers[path];
    if (answer is ApiException) throw answer;
    if (answer is Map<String, dynamic> Function(Map<String, dynamic>?)) return answer(body);
    return (answer as Map<String, dynamic>?) ?? <String, dynamic>{};
  }
}

class _SignedIn extends AuthNotifier {
  _SignedIn(super.api) {
    state = const AuthState(loading: false, authenticated: true, user: {'name': 'Ananya', 'hasSafePin': true});
  }
}

Future<void> _pump(WidgetTester tester, ApiClient api, Widget home) async {
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith((ref) => _SignedIn(api)),
      ],
      child: MaterialApp(theme: AppTheme.light(), home: home),
    ),
  );
  await tester.pump();
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('Call on a laptop shows the number with a Copy button', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    final api = _FakeApi({
      '/family/people/u2/trip': {'name': 'Meera', 'phone': '+910000000001', 'trip': null},
    });
    await _pump(tester, api, const FamilyPersonScreen(userId: 'u2'));
    await tester.tap(find.text('Call Meera'));
    await tester.pumpAndSettle();
    expect(find.text('+910000000001'), findsOneWidget);
    await tester.tap(find.text('Copy number'));
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsOneWidget);
    expect(copied, '+910000000001');
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Copied'), findsNothing);
    debugDefaultTargetPlatformOverride = null;
    await tester.pumpWidget(const SizedBox());
  });

  group('PIN dialog', () {
    PinGateResult? result;
    var closed = false;

    Future<void> open(WidgetTester tester, _FakeApi api) async {
      result = null;
      closed = false;
      await _pump(
        tester,
        api,
        Builder(
          builder: (context) => Scaffold(
            body: ElevatedButton(
              onPressed: () async {
                result = await showPinGateDialog(context,
                    title: 'Check', message: 'Enter PIN', confirmLabel: 'Confirm', backLabel: 'Back');
                closed = true;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
    }

    Future<void> enter(WidgetTester tester, String pin) async {
      await tester.enterText(find.byType(TextField), pin);
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
    }

    testWidgets('wrong PIN shows tries left and stays open', (tester) async {
      final api = _FakeApi({
        '/auth/verify-pin': (Map<String, dynamic>? b) => <String, dynamic>{'ok': false, 'attemptsLeft': 3},
      });
      await open(tester, api);
      await enter(tester, '1111');
      expect(find.text('That PIN is not right. 3 tries left.'), findsOneWidget);
      expect(closed, isFalse);
      expect(api.calls.last, contains('{pin: 1111}'));
    });

    testWidgets('lockout disables entry and says when to try again', (tester) async {
      final until = DateTime.now().add(const Duration(minutes: 14, seconds: 30)).millisecondsSinceEpoch;
      final api = _FakeApi({
        '/auth/verify-pin': (Map<String, dynamic>? b) => <String, dynamic>{'ok': false, 'lockedUntilMs': until},
      });
      await open(tester, api);
      await enter(tester, '1111');
      expect(find.text('Too many wrong PINs. Locked, try again in 15 minutes.'), findsOneWidget);
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('right PIN closes with the PIN, duress is reported', (tester) async {
      final api = _FakeApi({
        '/auth/verify-pin': (Map<String, dynamic>? b) => <String, dynamic>{'ok': true, 'mode': 'duress'},
      });
      await open(tester, api);
      await enter(tester, '4321');
      expect(closed, isTrue);
      expect(result?.pin, '4321');
      expect(result?.duress, isTrue);
    });

    testWidgets('a short PIN is caught before any request', (tester) async {
      final api = _FakeApi({});
      await open(tester, api);
      await enter(tester, '12');
      expect(find.text('Enter your 4 to 6 digit PIN.'), findsOneWidget);
      expect(api.calls, isEmpty);
    });
  });

  group('SOS countdown', () {
    testWidgets('back does nothing and says to enter the PIN', (tester) async {
      await _pump(tester, _FakeApi({}), const SosCountdownScreen());
      expect(find.text('Enter your PIN to cancel SOS'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(find.byType(SosCountdownScreen), findsOneWidget);
      expect(find.widgetWithText(SnackBar, 'Enter your PIN to cancel SOS'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('cancel asks the server: a wrong PIN does nothing, a right one cancels', (tester) async {
      final api = _FakeApi({
        '/me/sos/cancel': (Map<String, dynamic>? b) => b?['pin'] == '1234'
            ? <String, dynamic>{'cancelled': true}
            : throw ApiException(403, 'INVALID_PIN', 'Incorrect PIN. 4 tries left.'),
      });
      await _pump(tester, api, const SosCountdownScreen());
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      // The countdown waits while the PIN is typed.
      await tester.pump(const Duration(seconds: 8));
      expect(find.text('Cancel SOS'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '0000');
      await tester.tap(find.text('Cancel SOS'));
      await tester.pumpAndSettle();
      expect(find.text('Incorrect PIN. 4 tries left.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '1234');
      await tester.tap(find.text('Cancel SOS'));
      await tester.pumpAndSettle();
      expect(find.text('SOS cancelled.'), findsOneWidget);
      // Nothing else is sent: the server alone decides what the PIN means.
      expect(api.calls, hasLength(2));
      expect(api.calls, everyElement(startsWith('POST /me/sos/cancel')));
      await tester.pumpWidget(const SizedBox());
    });
  });
}
