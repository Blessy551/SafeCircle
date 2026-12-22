import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:safecircle/core/providers/app_providers.dart';
import 'package:safecircle/features/auth/login_screen.dart';
import 'package:safecircle/features/auth/verify_email_screen.dart';
import 'package:safecircle/features/home/home_screen.dart';
import 'package:safecircle/main.dart';
import 'package:safecircle/services/api/api_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The account is unverified until the code 123456 is sent.
class _FakeApi extends ApiClient {
  /// What a local development server with no email service sends back.
  final String? devCode;

  _FakeApi({this.devCode});

  final calls = <(String, Map<String, dynamic>?)>[];

  Iterable<Map<String, dynamic>?> sent(String path) => calls.where((c) => c.$1 == path).map((c) => c.$2);

  @override
  Future<Map<String, dynamic>> request(String method, String path,
      {Map<String, dynamic>? body, bool auth = true, Duration? timeout}) async {
    calls.add((path, body));
    switch (path) {
      case '/auth/register':
        return {'email': body!['email'], if (devCode != null) 'devCode': devCode};
      case '/auth/login':
        throw ApiException(403, 'EMAIL_NOT_VERIFIED', 'Verify your email address to sign in.');
      case '/auth/verify-email':
        if (body!['code'] != '123456') {
          throw ApiException(400, 'INVALID_CODE', 'That code is not right. 4 tries left.');
        }
        return {
          'accessToken': 'a',
          'refreshToken': 'r',
          'user': {'name': 'Riya', 'email': body['email']},
        };
      case '/auth/forgot-password':
        return {};
      case '/auth/reset-password':
        if (body!['code'] != '123456') {
          throw ApiException(400, 'INVALID_RESET_CODE', 'That code is wrong or has expired.');
        }
        return {
          'accessToken': 'a',
          'refreshToken': 'r',
          'user': {'name': 'Riya', 'email': body['email']},
        };
      case '/circles':
        return {'circles': <Object>[]};
      case '/family/status':
        return {'people': <Object>[]};
      case '/notifications':
        return {'notifications': <Object>[], 'unread': 0};
      case '/trips':
        return {'trips': <Object>[]};
      default:
        return {};
    }
  }
}

class _SignedOut extends AuthNotifier {
  _SignedOut(super.api) {
    state = const AuthState(loading: false);
  }
}

Future<void> _open(WidgetTester tester, _FakeApi api) async {
  SharedPreferences.setMockInitialValues({});
  tester.view.physicalSize = const Size(375, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        apiClientProvider.overrideWithValue(api),
        authProvider.overrideWith((ref) => _SignedOut(api)),
      ],
      child: const SafeCircleApp(),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text));
  await tester.tap(find.text(text));
  await _settle(tester);
}

Future<void> _type(WidgetTester tester, String label, String text) =>
    tester.enterText(find.widgetWithText(TextField, label), text);

Future<void> _fillRegister(WidgetTester tester) async {
  await _tap(tester, 'Need an account? Register');
  await _type(tester, 'Full name', 'Riya');
  await _type(tester, 'Phone number', '+919876543210');
  await _type(tester, 'Email address', 'riya@example.com');
  await _type(tester, 'Password', 'password123');
}

void main() {
  setUpAll(() => GoogleFonts.config.allowRuntimeFetching = false);

  testWidgets('register needs matching passwords, then the emailed code signs in', (tester) async {
    final api = _FakeApi();
    await _open(tester, api);
    await _fillRegister(tester);
    await _type(tester, 'Confirm password', 'password124');
    await _tap(tester, 'Create account');
    expect(find.text('The passwords do not match.'), findsOneWidget);
    expect(api.sent('/auth/register'), isEmpty);

    await _type(tester, 'Confirm password', 'password123');
    await tester.pump();
    expect(find.text('The passwords do not match.'), findsNothing);
    // No age question: matching passwords are enough to send the form.
    expect(find.byType(CheckboxListTile), findsNothing);
    await _tap(tester, 'Create account');
    expect(api.sent('/auth/register').single, {
      'name': 'Riya',
      'email': 'riya@example.com',
      'phone': '+919876543210',
      'password': 'password123',
    });
    expect(find.text('Check your email.'), findsOneWidget);
    expect(find.textContaining('riya@example.com'), findsOneWidget);

    await _type(tester, '6-digit code', '111111');
    await _tap(tester, 'Verify email');
    expect(find.text('That code is not right. 4 tries left.'), findsOneWidget);
    await _type(tester, '6-digit code', '123456');
    await _tap(tester, 'Verify email');
    expect(find.byType(VerifyEmailScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('"Wrong email? Go back" returns to the filled-in form', (tester) async {
    await _open(tester, _FakeApi());
    await _fillRegister(tester);
    await _type(tester, 'Confirm password', 'password123');
    await _tap(tester, 'Create account');
    // A code was just sent, so the button counts down.
    final button = find.widgetWithText(OutlinedButton, 'Send a new code');
    expect(find.textContaining('Send a new code in'), findsOneWidget);
    expect(button, findsNothing);

    await _tap(tester, 'Wrong email? Go back');
    expect(find.byType(VerifyEmailScreen), findsNothing);
    expect(find.byType(LoginScreen), findsOneWidget);
    expect(find.text('riya@example.com'), findsOneWidget);
    expect(find.text('Create account'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('signing in unverified opens the code screen, where a new code can be sent', (tester) async {
    final api = _FakeApi();
    await _open(tester, api);
    await _type(tester, 'Email address', 'riya@example.com');
    await _type(tester, 'Password', 'password123');
    await _tap(tester, 'Sign in');
    expect(find.byType(VerifyEmailScreen), findsOneWidget);

    await _tap(tester, 'Send a new code');
    expect(api.sent('/auth/resend-code').single, {'email': 'riya@example.com', 'password': 'password123'});
    expect(find.text('New code sent. Older codes no longer work.'), findsOneWidget);
    expect(find.textContaining('Send a new code in'), findsOneWidget);
    expect(tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('forgot password: the emailed code sets a new password and signs in', (tester) async {
    final api = _FakeApi();
    await _open(tester, api);
    await _type(tester, 'Email address', 'riya@example.com');
    await _tap(tester, 'Forgot password?');
    // The address typed on the sign-in form is carried over.
    await _tap(tester, 'Send code');
    expect(api.sent('/auth/forgot-password').single, {'email': 'riya@example.com'});
    expect(find.text('If riya@example.com has an account, we sent it a 6-digit code.'), findsOneWidget);
    expect(find.textContaining('Send a new code in'), findsOneWidget);

    await _type(tester, '6-digit code', '111111');
    await _type(tester, 'New password', 'short');
    await _tap(tester, 'Save and sign in');
    expect(find.text('Password must be at least 8 characters'), findsOneWidget);
    await _type(tester, 'New password', 'new-password');
    await _type(tester, 'Confirm new password', 'other-password');
    await _tap(tester, 'Save and sign in');
    expect(find.text('The passwords do not match.'), findsOneWidget);
    expect(api.sent('/auth/reset-password'), isEmpty);

    await _type(tester, 'Confirm new password', 'new-password');
    await _tap(tester, 'Save and sign in');
    expect(find.text('That code is wrong or has expired.'), findsOneWidget);
    await _type(tester, '6-digit code', '123456');
    await _tap(tester, 'Save and sign in');
    expect(api.sent('/auth/reset-password').last,
        {'email': 'riya@example.com', 'code': '123456', 'password': 'new-password'});
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 9));
  });

  testWidgets('forgot password is offered on sign in only, and leads back', (tester) async {
    await _open(tester, _FakeApi());
    await _tap(tester, 'Forgot password?');
    await _tap(tester, 'Send code');
    expect(find.text('Enter your email address.'), findsOneWidget);
    await _tap(tester, 'Back to sign in');
    await _tap(tester, 'Need an account? Register');
    expect(find.text('Forgot password?'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a test server with no email service shows the code and fills it in', (tester) async {
    final api = _FakeApi(devCode: '123456');
    await _open(tester, api);
    await _fillRegister(tester);
    await _type(tester, 'Confirm password', 'password123');
    await _tap(tester, 'Create account');
    expect(find.textContaining('Your code is 123456'), findsOneWidget);
    await _tap(tester, 'Verify email');
    expect(find.byType(HomeScreen), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 9));
  });
}
